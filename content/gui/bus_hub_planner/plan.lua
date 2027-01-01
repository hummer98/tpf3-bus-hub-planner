-- Bus Hub Planner: the plan of one town and its Undo/Redo (pure Lua).
--
-- A plan:
--   town, option (1..3, the placement option), hub ({kind = "cand", id =
--   station group} or {kind = "stop", id = stop id}),
--   stops = { {id, x, y, name, group, excluded, phys, existing, entity, cap} }
--     id: "n<k>" for a stop this mod places, "g<station group>" for one the
--     town already had; phys: it exists in the game; existing: it was there
--     before the plan (placed by hand or by another mod); excluded: taken
--     out of the plan; an excluded stop that is not in the game marks a
--     place the placement options keep away from (plan.avoidPlaces); an
--     excluded stop in the game is not counted by them and they keep away
--     from it too (plan.excludedPlaces, BHP-56)
--     cargoOut: excluded by the planner because only cargo stops there
--     (plan.excludeCargo), not by the player; kept: the player put the
--     stop back (excluded by the planner or by hand), so it is not
--     excluded for its cargo again
--     hand: a stop still to place that the player put where it is (added or
--     moved by hand): the placement options leave it (plan.changeOption).
--     edge, param: the street and the share along it the player pointed at
--     (handstop.lua); it is placed there and on no other street
--     erase: a stop in the game the player deleted, still there till the
--     stops tab's button: { excluded, kept, cargoOut, lineIn } as they were
--     before (plan.unerase), x, y where it stood then (plan.markPlace). It is excluded meanwhile, so nothing counts it
--     from: a stop in the game the player moved: { entity, x, y, ... } what
--     it is in the game (FROM). The stop itself is then one still to place
--     (hand) at its new place, with its id, name, group and order
--     (plan.relocateStop, plan.unmove)
--     tramOnly: only trams stop there (the base game's Underground Stop;
--     read.tramOnly): in no bus group the planner makes or changes, and no
--     hub (spec 11.75). Read from the game at each open, not saved
--     alsoIn: { [group id] = true } the other groups a stop is in: a stop
--     of two lines of the game is in both groups read from them (model's
--     readGroups); s.group is the first, the one its mark is coloured by
--     on the lines tab, unless the current group is one of alsoIn: then
--     the current group's (model.stopGroup, spec 3.3 2026-12-12)
--   groups = { {id, name, color, kind = "p2p" | "loop1" | "loop", mode, veh, built, lines, order,
--     start, origin, gameColor, kindAuto, kindFirst, loopKind, loopOrder} }
--     The groups are not saved (a plan may be lost with
--     the window): the window reads them from the game's
--     lines at each open (model.readGroups), so a group shows the order,
--     the vehicles and the first stop the game has
--     start: the group's own first stop when its game line starts at
--     another stop than the plan's hub: { group = station group, stop = the
--     plan's stop id or nil (a terminal) }; nil = the plan's hub
--     origin: what the game had when the window opened: { lines, kind,
--     mode, veh, order = stop ids, hub = the signature's hub part, color }
--     (plan.originDiff); nil for a group made in the window
--     gameColor: the game line's colour {r, g, b} (0..1), or the one chosen
--     in the swatch's colour chooser (plan.setColor); color is then the
--     palette's nearest
--     kind: "p2p" out-and-back (one line), "loop1" a loop one way (one
--     line, clockwise unless ordered by hand), "loop" a loop both ways (two
--     lines); a save from
--     before the one-way loop has "loop" for the loop both ways
--     kindAuto: its kind follows its stops (plan.autoKind, spec 11.64,
--     11.86): a loop one way with enough stops for one, else out-and-back.
--     A new group, the first group of a town with no lines, and an out-and-
--     back in the game with too few stops for a loop (plan.markKind: at the
--     open and after a build); till the player chooses another kind. Not
--     saved (the groups are not)
--     kindFirst: with kindAuto, the first group of a town with no lines, not
--     built yet: a loop one way with too few stops for an out-and-back too
--     loopKind: the loop it is while it has enough stops for one ("loop1" |
--     "loop"; spec 11.96), kept while it runs out-and-back for want of them:
--     the plan is not built yet, so stops put back give the loop it was. nil
--     when it was none, and once out-and-back is built or chosen (plan.
--     noteKind). Not saved, and no change by itself
--     loopOrder: with loopKind, its stops' order when it got too few:
--     { ids = stop ids, put = the g.put of then } or { auto = true } (no hand
--     order); nil otherwise. A stop taken out of the group loses its place in
--     order, and would come back where it adds least, maybe the other way
--     round: the same stops again take this order (plan.autoKind)
--     mode: "bus" (also nil, the default) or "tram" (its lines get track on
--     the streets they run along, track.lua)
--     built: the signature (kind, mode and stops) when its lines were made
--     order: the stop ids in the order the player set by hand (the out-and-
--     back's way out, the loop's first line); nil = the automatic order
--     (by road distance, model.lua). A hand order never changes by itself:
--     a stop that comes into the group goes to its end (into the game's order,
--     plan.inserts: to the place that adds least, plan.tidyOrders), one
--     that leaves drops out.
--     A stop excluded by hand, or made the hub, keeps its place in it,
--     unseen (plan.keepsPlace), and comes back there (spec 11.13, 11.55)
--     builtOrder: the stop ids in the order the lines were built with
--     (game_build), and order from then on (plan.takeLineOrder)
--     put: the ids plan.tidyOrders put into the order since (a list, nil
--     for none): the planner's places, not moves of the player's
--     (plan.inserts); nil again when the player moves a stop
--     route: how its stops are joined (weights.lua: { mode = "vanilla" |
--     "bhp", turn, homes, hub }, spec 3.9, 11.36), the group's own; a new
--     group takes the last one chosen (plan.newRoute), one read from the
--     game the default (Vanilla) until the saved values come (spec 4.3).
--     A tram group keeps the mode it had as a bus group here and has a
--     fourth level, track (nil: not set, 無視), which no last choice gives a
--     new group; its own switch is tramMode (spec 3.9, 11.51)
--     tramMode: a tram group's "標準｜カスタム" ("vanilla" / "bhp"; nil:
--     カスタム), apart from route.mode so that a group made a bus again
--     has the bus switch it had. Used only while its lines are tram lines
--     (plan.tramLines): a group with none, or with bus lines, is カスタム
--     (plan.tramMode)
--     routeMark: its lines were built by BHP's own tram way (the fifth field
--     of their row in the save, spec 4.3): a built tram group without it is
--     shown as the game runs it. Kept when the group is made a bus group,
--     till its next build (plan.routeBackToVanilla)
--     routeBase: the route's text (plan.routeKey) when the group was read
--     at open or built last; the route set apart from it makes the group
--     changed (plan.status). nil = the default's (Vanilla)
--   current: the group the map clicks go to
--   erased = { {x, y} } the places of the stops the player deleted (one in
--     the game: once it is gone, plan.eraseDone): the options keep away from them as from an excluded stop's
--     (plan.avoidPlaces), without a stop left in the plan
--   goneIds = { [stop id] = true } the ids of the stops deleted in the game
--     with the window open (plan.dropGone): given to no new stop, as the
--     built groups' signatures still name them. Not saved: the signatures
--     are made anew at the open
--
-- Every change goes through plan.commit, which keeps the state before it
-- for Undo. The window keeps the history next to the plan; it is not saved.
local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"
local hand = require "hummer_bus_hub_planner::/gui/bus_hub_planner/handstop.lua"

local plan = {}

plan.COLORS = 10              -- palette size (bhp.css.lua, bhp-c1 .. bhp-c10)
plan.NEUTRAL = 0              -- colour 0: the first, not yet sorted group
plan.DEFAULT_VEH = 2
plan.MAX_UNDO = 100

-- Deep copy of plain data. Tables met twice are copied once (a cycle stays a
-- cycle); functions and userdata are kept as they are.
function plan.clone(v, seen)
	if type(v) ~= "table" then return v end
	seen = seen or {}
	if seen[v] then return seen[v] end
	local c = {}
	seen[v] = c
	for k, x in pairs(v) do c[plan.clone(k, seen)] = plan.clone(x, seen) end
	return c
end

function plan.stop(state, id)
	for _, s in ipairs(state.stops) do
		if s.id == id then return s end
	end
	return nil
end

function plan.group(state, id)
	for _, g in ipairs(state.groups or {}) do
		if type(g) == "table" and g.id == id then return g end
	end
	return nil
end

-- The name of a group as the player sees it and as its new lines get it:
-- the one the player gave it (customName, namestore.lua), else its number's
-- (name: "Group n", or "#n" till the window names it). The one place that
-- chooses, so no text shows the number of a named group.
function plan.groupName(g)
	if type(g) ~= "table" then return nil end
	return g.customName or g.name
end

-- The stop of the plan that is the hub: the stop chosen as the hub, or
-- the plan's stop at a station hub's station group (a terminal is a stop
-- of the plan since 2026-11-30: all alike but the hub,
-- terminal or street stop). nil when none.
function plan.hubStopId(state)
	local h = state and state.hub
	if not h then return nil end
	if h.kind == "stop" then return h.id end
	if h.kind == "cand" then
		for _, s in ipairs(state.stops or {}) do
			if s.phys and s.entity ~= nil and s.entity == h.id then
				return s.id
			end
		end
	end
	return nil
end

-- Whether a stop counts in its groups: not excluded, or excluded but read
-- into a group from a game line that stops there (lineIn, model.readGroups;
-- the stop joins the group's order, and
-- excluding counts for the coverage plan only). A stop excluded in the window
-- drops out of its group's lines as before.
function plan.counts(s)
	return type(s) == "table" and (not s.excluded or s.lineIn == true)
end

-- Whether a stop is in the group (its first group, or one of the others
-- of a stop two game lines share: alsoIn).
function plan.inGroup(s, gid)
	if gid == nil or type(s) ~= "table" then return false end
	return s.group == gid or (type(s.alsoIn) == "table" and s.alsoIn[gid] == true)
end

-- Whether a stop is in any group of the plan.
function plan.inAnyGroup(state, s)
	if s.group ~= nil and plan.group(state, s.group) then return true end
	for gid in pairs(type(s.alsoIn) == "table" and s.alsoIn or {}) do
		if plan.group(state, gid) then return true end
	end
	return false
end

-- The stop id a group's lines start at, which is not in its stop list:
-- the group's own first stop (start, read from the game) or the plan's hub
-- stop (nil for a station hub, or a terminal as the start).
function plan.groupHubId(state, g)
	if type(g) == "table" and type(g.start) == "table" then return g.start.stop end
	return plan.hubStopId(state)
end

-- The stops of a group, without excluded ones (plan.counts) and without
-- its hub. A group that does not stop at the hub (noHub) leaves the plan's
-- hub out too: its lines do not stop there.
function plan.groupStops(state, gid)
	local hubId = plan.groupHubId(state, plan.group(state, gid))
	local out = {}
	for _, s in ipairs(state.stops) do
		if plan.inGroup(s, gid) and plan.counts(s) and s.id ~= hubId then out[#out + 1] = s end
	end
	return out
end

-- Whether a group's lines stop at a tram-only stop (spec 11.75): one of the
-- stops that count in it (plan.counts: also one excluded by hand that its
-- game line runs through), or its own first stop (start). Such a group is
-- no bus group: no bus can stop there.
function plan.hasTramOnly(state, g)
	if type(state) ~= "table" or type(g) ~= "table" then return false end
	local start = type(g.start) == "table" and g.start.stop or nil
	for _, s in ipairs(state.stops or {}) do
		if s.tramOnly and ((plan.counts(s) and plan.inGroup(s, g.id)) or (start ~= nil and s.id == start)) then
			return true
		end
	end
	return false
end

-- Whether the hub is none of a build's business (spec 11.75): groups (those
-- it makes or rewrites) all run without the plan's hub (noHub, or their own
-- first stop), and one of them has a tram-only stop. In a town of tram-only
-- stops there may be no stop to be the hub, or one not placed yet: such a
-- build must not end there or place it. Groups without a tram-only stop
-- keep the hub's step as it was.
function plan.hubUnused(state, groups)
	local any = false
	for _, g in ipairs(type(groups) == "table" and groups or {}) do
		if not g.noHub and type(g.start) ~= "table" then return false end
		if plan.hasTramOnly(state, g) then any = true end
	end
	return any
end

-- A stop the planner itself puts into a group (not the player's join: a
-- fresh plan, an option, a stop put back, the cargo's exclusion, the open)
-- leaves the bus groups when only trams stop there (spec 11.75): the group
-- it was in may be a bus group by now. A tram group it is in stays, the
-- first in the list's order as its group; none: it is in no group, for the
-- player to sort. Any other stop is left as it is.
function plan.settleTramOnly(state, s)
	if type(s) ~= "table" or not s.tramOnly then return end
	local trams = {}
	for _, g in ipairs(state.groups or {}) do
		if plan.inGroup(s, g.id) and plan.mode(g) == "tram" then trams[#trams + 1] = g.id end
	end
	if s.group == nil or plan.mode(plan.group(state, s.group)) ~= "tram" then s.group = trams[1] end
	local also = {}
	for _, gid in ipairs(trams) do
		if gid ~= s.group then also[gid] = true end
	end
	s.alsoIn = next(also) and also or nil
end

-- The stops of a group that are in the game: the lines tab works with the
-- placed stops only (the stops tab places them), so its lines, the group's
-- stop count and list leave a stop still to place out.
function plan.placedGroupStops(state, gid)
	local out = {}
	for _, s in ipairs(plan.groupStops(state, gid)) do
		if s.phys then out[#out + 1] = s end
	end
	return out
end

-- The group's stops in its hand order, or nil when it has none. Stops of
-- the group missing from the list come at the end (in the plan's order);
-- ids no longer in the group are left out.
function plan.handOrder(state, g)
	if type(g) ~= "table" or type(g.order) ~= "table" then return nil end
	local stops = plan.groupStops(state, g.id)
	local byId, used, out = {}, {}, {}
	for _, s in ipairs(stops) do byId[s.id] = s end
	for _, id in ipairs(g.order) do
		local s = byId[id]
		if s and not used[id] then
			used[id] = true
			out[#out + 1] = s
		end
	end
	for _, s in ipairs(stops) do
		if not used[s.id] then out[#out + 1] = s end
	end
	return out
end

-- Whether the group's hand order keeps the stops it shares with
-- g.builtOrder in that order. apart: ids left out of it (a list, or nil).
local function sameRun(state, g, apart)
	local hand, built = plan.handOrder(state, g), g.builtOrder
	if not hand or type(built) ~= "table" then return false end
	local inBuilt, inHand = {}, {}
	for _, id in ipairs(built) do inBuilt[id] = true end
	for _, id in ipairs(type(apart) == "table" and apart or {}) do inBuilt[id] = nil end
	for _, s in ipairs(hand) do inHand[s.id] = inBuilt[s.id] end
	local a, b = {}, {}
	for _, s in ipairs(hand) do
		if inBuilt[s.id] then a[#a + 1] = s.id end
	end
	for _, id in ipairs(built) do
		if inHand[id] then b[#b + 1] = id end
	end
	if #a ~= #b then return false end
	for i = 1, #a do
		if a[i] ~= b[i] then return false end
	end
	return true
end

-- How the group's order is to be named: "auto" (no hand order, g.order
-- nil), "game" (a hand order that keeps the stops shared with g.builtOrder,
-- the order last read from or written to the game, in that order) or
-- "hand" (another order than that, or never built). Only the shared stops
-- are compared: a stop that comes in goes in between them
-- (plan.tidyOrders) and one that leaves drops out, neither reorders the
-- line, so the game's order still runs (spec 3.6). What the row tells the
-- player, so never "game" for another order than the game's; where a stop
-- that comes in goes is plan.inserts'.
function plan.orderKind(state, g)
	if not plan.handOrder(state, g) then return "auto" end
	return sameRun(state, g) and "game" or "hand"
end

-- Whether a stop that comes into the group with no place goes where it
-- adds least (plan.tidyOrders), not to the end: a line's order the player
-- has not moved. Not orderKind "game" alone: a stop of the line that left
-- and was put in again elsewhere (g.put) makes that "hand", but by the
-- planner's place, and the next stop would go to the end (BHP-115).
function plan.inserts(state, g)
	return type(g) == "table" and sameRun(state, g, g.put)
end

-- Whether stop s keeps its place in group g's hand order while it is out
-- of the group's stops (spec 11.13, 7 D): a stop still of the group (its
-- group or alsoIn) that the player excluded, or that is the hub now (its
-- lines start there, plan.setHub). Put back, or the hub moved on, it
-- comes in at that place again, so a change taken back leaves the order,
-- and the built group, as they were (a stop excluded
-- by mistake came back last and the group read "changed"; the hub tried on
-- a stop of the line and back, the same: BHP-115).
-- Not a stop the planner took out for its cargo (cargoOut): that one has
-- no place and comes in as any stop without one (plan.tidyOrders).
function plan.keepsPlace(state, g, s)
	if type(g) ~= "table" or type(s) ~= "table" then return false end
	if s.excluded and s.cargoOut then return false end
	return plan.inGroup(s, g.id) and (not plan.counts(s) or s.id == plan.groupHubId(state, g))
end

-- The hand orders written out again after a change of the plan: the
-- group's stops in their order, a stop that keeps its place
-- (plan.keepsPlace) where it was. A group left with none of either has
-- none.
-- The one way a stop without a place comes into an order, whatever brought
-- it into the group (joined, put back, the hub moved on, ...: every change
-- that can ends here, so none has to see to it). On the line's order
-- (plan.inserts) it goes where state.placeOf(g, others, s) says among
-- the group's placed stops others, in the line's order: 1 .. #others + 1,
-- the place that adds least (model.act's, given for the one change as
-- firstMode). The line's own stops keep their order (BHP-115: at the
-- end, a stop by the line's middle was reached last and the line ran its
-- length again). In an order the player set, or with no placeOf: the end. An automatic order (nil) is worked
-- out whole.
function plan.tidyOrders(state)
	-- first: where a stop goes into a line depends on its kind, and a loop
	-- short of stops keeps the order it had with them (g.loopOrder)
	plan.autoKind(state)
	local placeOf = type(state.placeOf) == "function" and state.placeOf or nil
	for _, g in ipairs(state.groups) do
		if g.order ~= nil then
			local shown, used, ids = {}, {}, {}
			local list = plan.groupStops(state, g.id)
			for _, s in ipairs(list) do shown[s.id] = true end
			for _, id in ipairs(type(g.order) == "table" and g.order or {}) do
				if not used[id] and (shown[id] or plan.keepsPlace(state, g, plan.stop(state, id))) then
					used[id] = true
					ids[#ids + 1] = id
				end
			end
			g.order = ids
			local new = {}
			for _, s in ipairs(list) do
				if not used[s.id] then new[#new + 1] = s end
			end
			if #new > 0 and placeOf then
				g.put = type(g.put) == "table" and g.put or {}
				for _, s in ipairs(new) do g.put[#g.put + 1] = s.id end
			end
			local line = #new > 0 and placeOf ~= nil and plan.inserts(state, g)
			for _, s in ipairs(new) do
				-- (those of new not put in yet are no stops of the line)
				local others = {}
				for _, x in ipairs(line and plan.orderOthers(state, g, s.id) or {}) do
					if used[x.id] then others[#others + 1] = x end
				end
				plan.putAt(g, s.id, others, line and placeOf(g, others, s) or nil)
				used[s.id] = true
			end
			if #g.order == 0 then g.order, g.put = nil, nil end
		end
	end
end

function plan.signature(state, g)
	local ids = {}
	local hand = plan.handOrder(state, g)
	for _, s in ipairs(hand or plan.groupStops(state, g.id)) do ids[#ids + 1] = s.id end
	-- the automatic order follows from the stops, so their set is enough;
	-- a hand order is part of what the lines were built with
	if not hand then table.sort(ids) end
	local hub = plan.hubKey(state, g)
	-- a tram group's lines need track: turning a built bus group into a tram
	-- group (or back) is a change to build. A bus group's signature is as it
	-- was before groups had a mode, so a saved built group stays built.
	local mode = g.mode == "tram" and "tram:" or ""
	return mode .. g.kind .. ":" .. hub .. ":" .. (hand and "hand:" or "") .. table.concat(ids, ",")
end

-- The signature's hub part: every line starts there, so moving the hub
-- changes the built lines too. A group read from a game line that starts
-- at another stop (start) keeps that stop: the plan's hub is not its. A
-- group that does not stop at the hub (noHub) has none: moving the hub
-- leaves its lines as they are, and switching it is a change.
function plan.hubKey(state, g)
	if type(g) == "table" and g.noHub then return "nohub" end
	if type(g) == "table" and type(g.start) == "table" then return "start" .. tostring(g.start.group) end
	local h = state.hub
	return h and (tostring(h.kind) .. tostring(h.id)) or "-"
end

-- What differs from the game as the window read it at open (g.origin): a
-- list of "kind", "mode", "noHub", "stops", "order", "hub", "veh",
-- "waypoints", "route", empty when
-- nothing; nil for a group with no origin (made in the window). The
-- "changed" status is the signature's (plan.status); this names its parts
-- (and veh, which is no part of it: - lowers the number for builds only).
function plan.originDiff(state, g)
	local o = type(g) == "table" and g.origin
	if type(o) ~= "table" then return nil end
	local out = {}
	if g.kind ~= o.kind then out[#out + 1] = "kind" end
	if plan.mode(g) ~= (o.mode or "bus") then out[#out + 1] = "mode" end
	local switched = (g.noHub == true) ~= (o.noHub == true)
	if switched then out[#out + 1] = "noHub" end
	local now = {}
	for _, s in ipairs(plan.handOrder(state, g) or plan.groupStops(state, g.id)) do now[#now + 1] = s.id end
	local was = type(o.order) == "table" and o.order or {}
	local a, b = {}, {}
	for _, id in ipairs(now) do a[#a + 1] = id end
	for _, id in ipairs(was) do b[#b + 1] = id end
	table.sort(a)
	table.sort(b)
	if table.concat(a, ",") ~= table.concat(b, ",") then
		out[#out + 1] = "stops"
	elseif g.order == nil or table.concat(now, ",") ~= table.concat(was, ",") then
		out[#out + 1] = "order"
	end
	-- switching the toggle changes the hub part too: named once, as noHub
	if not switched and plan.hubKey(state, g) ~= o.hub then out[#out + 1] = "hub" end
	if g.veh ~= o.veh then out[#out + 1] = "veh" end
	-- the route as read at open (an origin from before the route: Vanilla)
	if not plan.sameRoute(g, o.route) then out[#out + 1] = "route" end
	return out
end

-- A signature (plan.signature) taken apart: { mode = "bus" / "tram", kind,
-- hub (plan.hubKey's), hand (a hand order), ids = { stop ids } }; nil for
-- what is no signature. The hub key, the kind and the stop ids have no ":"
-- or "," of their own, so the parts come back as they went in.
function plan.signatureParts(sig)
	if type(sig) ~= "string" then return nil end
	local mode, rest = "bus", sig
	if rest:sub(1, 5) == "tram:" then mode, rest = "tram", rest:sub(6) end
	local kind, hub, tail = rest:match("^([^:]*):([^:]*):(.*)$")
	if not kind then return nil end
	local hand = false
	if tail:sub(1, 5) == "hand:" then hand, tail = true, tail:sub(6) end
	local ids = {}
	for id in tail:gmatch("[^,]+") do ids[#ids + 1] = id end
	return { mode = mode, kind = kind, hub = hub, hand = hand, ids = ids }
end

-- What differs from the group's lines as they are in the game (g.built,
-- the signature the "changed" status compares with: read at open, or made
-- by the build in this window), for the section's orange values (spec 3.6,
-- 11.8): a list of "stops" (another set of stops), "mode", "kind", "noHub"
-- (the toggle), empty when none of them; nil for a group with no lines
-- (status "new": nothing to compare with). The order and the hub's place
-- are no part of it: they change the route only (the "changed" status).
function plan.builtDiff(state, g)
	if type(g) ~= "table" or not g.built then return nil end
	local was = plan.signatureParts(g.built)
	local now = plan.signatureParts(plan.signature(state, g))
	local out = {}
	if not was or not now then return out end
	local a, b = {}, {}
	for _, id in ipairs(was.ids) do a[#a + 1] = id end
	for _, id in ipairs(now.ids) do b[#b + 1] = id end
	table.sort(a)
	table.sort(b)
	if table.concat(a, ",") ~= table.concat(b, ",") then out[#out + 1] = "stops" end
	if was.mode ~= now.mode then out[#out + 1] = "mode" end
	if was.kind ~= now.kind then out[#out + 1] = "kind" end
	if (was.hub == "nohub") ~= (now.hub == "nohub") then out[#out + 1] = "noHub" end
	return out
end

-- "new" (no lines yet), "built" (lines match the plan) or "changed". A
-- group whose route was set apart from the one it was opened or built
-- with is changed (plan.routeChanged, spec 4.4). A waypoint removed in
-- the window changes nothing here: it goes off the game's line at once
-- (spec 11.48, model.dropWaypoint), the plan as it was. A group whose
-- lines are half way between buses and trams (g.switch, spec 11.87) is
-- changed whatever the plan says: its lines are not what they were, and the
-- build is what brings them to one kind.
function plan.status(state, g)
	if not g.built then return "new" end
	if g.switch ~= nil then return "changed" end
	if g.built == plan.signature(state, g) and not plan.routeChanged(g) then
		return "built"
	end
	return "changed"
end

-- The plan's one group with no lines that nobody made by hand (spec 11.82:
-- the first group of a town with no lines), as the open left it; nil when
-- there is none. plan.unbuilt sets the group against it. hasLines as in
-- plan.fresh.
function plan.firstMark(state, hasLines)
	for _, g in ipairs(type(state) == "table" and state.groups or {}) do
		if plan.status(state, g) == "new" then
			local order = nil
			if type(g.order) == "table" then
				order = {}
				for i, id in ipairs(g.order) do order[i] = id end
			end
			local mark = { id = g.id, kind = g.kind, kindAuto = g.kindAuto, kindFirst = g.kindFirst, mode = plan.mode(g),
				route = plan.routeKey(g), name = g.customName, color = plan.colorText(g.gameColor),
				veh = g.veh, noHub = g.noHub == true, start = type(g.start) == "table" and g.start.group or nil,
				order = order, hubStop = plan.hubStopId(state),
				-- a stop that comes into the plan later joins this group by itself
				joins = plan.newStopGroup(state, hasLines) == g.id, stops = {} }
			for _, s in ipairs(state.stops or {}) do
				if not s.excluded then mark.stops[s.id] = plan.inGroup(s, g.id) == true end
			end
			return mark
		end
	end
	return nil
end

-- A colour of the game's as a text, "" for none
function plan.colorText(c)
	if type(c) ~= "table" then return "" end
	return string.format("%.3f,%.3f,%.3f", tonumber(c[1]) or 0, tonumber(c[2]) or 0, tonumber(c[3]) or 0)
end

-- What the plan has on the lines tab that no line of the game has, and
-- that reading the game's lines again would lose (spec 11.82): "changed" (a
-- built group changed), "new" (a group made by hand), or the part of the
-- first group (mark: plan.firstMark's) that is not as the open made it;
-- nil when there is nothing. The stops tab's work (the option, the stops
-- added, moved, deleted, excluded) is not among it, nor the stops the first
-- group has more or fewer by it: the save keeps that. A built group whose
-- lines went from the game is none either: its status stays "built".
function plan.unbuilt(state, mark)
	if type(state) ~= "table" then return nil end
	local g = nil
	for _, x in ipairs(state.groups or {}) do
		local st = plan.status(state, x)
		if st == "changed" then return "changed" end
		if st == "new" then
			if type(mark) ~= "table" or x.id ~= mark.id then return "new" end
			g = x
		end
	end
	if not g then return nil end
	-- (while the kind follows the stops it is nobody's choice; one chosen
	-- by hand is a change only when it is not what the stops give. The
	-- choice took g's own marks away, so it is the open's that tell)
	if not g.kindAuto then
		local kind, given = g.kind, nil
		if kind == "p2p" and g.loopKind then
			-- (out-and-back for want of stops: the loop it is with them is
			-- what a reading again would lose, spec 11.96)
			kind, given = g.loopKind, mark.kindAuto and "loop1" or mark.kind
		else
			given = mark.kindAuto and plan.autoKindOf(state, g, mark.kindFirst, mark.kind) or mark.kind
		end
		if kind ~= given then return "kind" end
	end
	if plan.mode(g) ~= mark.mode then return "mode" end
	if plan.routeKey(g) ~= mark.route then return "route" end
	if g.customName ~= mark.name then return "name" end
	if plan.colorText(g.gameColor) ~= mark.color then return "color" end
	if g.veh ~= mark.veh then return "veh" end
	if (g.noHub == true) ~= mark.noHub then return "noHub" end
	if (type(g.start) == "table" and g.start.group or nil) ~= mark.start then return "start" end
	-- the stops put in or taken out by hand. The hub's own stop goes in and
	-- out with the hub, which the save keeps
	local hub, here = plan.hubStopId(state), {}
	for _, s in ipairs(state.stops or {}) do
		here[s.id] = true
		if not s.excluded and s.id ~= hub and s.id ~= mark.hubStop then
			local was = mark.stops[s.id]
			if was == nil then was = mark.joins and not s.tramOnly end
			-- (a stop only trams stop at leaves a bus group by itself)
			if (plan.inGroup(s, g.id) == true) ~= was and not (s.tramOnly and mark.stops[s.id] == nil) then return "stops" end
		end
	end
	if (type(g.order) == "table") ~= (mark.order ~= nil) then return "order" end
	if mark.order then
		local a, b, inA, inB = {}, {}, {}, {}
		for _, id in ipairs(mark.order) do inA[id] = true end
		for _, id in ipairs(g.order) do inB[id] = true end
		for _, id in ipairs(mark.order) do if inB[id] and here[id] then a[#a + 1] = id end end
		for _, id in ipairs(g.order) do if inA[id] and here[id] then b[#b + 1] = id end end
		if table.concat(a, ",") ~= table.concat(b, ",") then return "order" end
	end
	return nil
end

-- Whether the group's lines run as planned apart from its route (plan.
-- routeChanged): its order and stops are the built ones, so the map, the
-- orange values and the line buttons treat it as built; only its status
-- (the frame, the build) says changed.
function plan.routeBuilt(state, g)
	return g.built ~= nil and g.built == plan.signature(state, g)
end

-- One waypoint's key (the stop list's waypoint rows, the map's marks and
-- build.editLine's dropWaypoint, spec 11.30, 11.48): the station group of
-- the stop it follows and its edgePos, "<group>|<entity>:<lane>:<param>"
-- (param to 4 places: the line manager's waypoints are not that near each
-- other). The same at two visits of one station group (an out-and-back's
-- way back): a waypoint is told by its line, visit and place too. A
-- station group's text has no "|", so oneway.waypointFate's lookup of a
-- stop never finds one. nil when a part is missing.
function plan.waypointKey(group, entity, lane, param)
	if group == nil or type(entity) ~= "number" or type(lane) ~= "number" or type(param) ~= "number" or param ~= param then
		return nil
	end
	return string.format("%s|%s:%s:%.4f", tostring(group), tostring(entity), tostring(lane), param)
end

-- The station group's text of a waypoint's key (plan.waypointKey), or nil
-- for what is no waypoint's key (a stop's).
function plan.waypointKeyStop(key)
	if type(key) ~= "string" then return nil end
	return key:match("^([^|]+)|")
end

function plan.anyBuilt(state)
	for _, g in ipairs(state.groups) do
		if g.built then return true end
	end
	return false
end

-- The kinds of group and how many lines each runs.
plan.KINDS = { p2p = 1, loop1 = 1, loop = 2 }

-- Whether a kind runs round from the hub back to it (a loop, one way or
-- both), not out and back the same way.
function plan.isLoop(kind)
	return kind == "loop" or kind == "loop1"
end

-- How many lines a group of the kind runs.
function plan.lineCount(kind)
	return plan.KINDS[kind] or 1
end

-- Whether a group has enough stops for its lines: a loop needs two stops
-- besides the hub (with one it would be an out-and-back), an out-and-back one.
-- A group that does not stop at the hub has no hub among its stops: a loop
-- needs three (with two it would run out and back), an out-and-back two (a
-- line of one stop goes nowhere).
function plan.buildable(state, g)
	local n = #plan.groupStops(state, g.id)
	local extra = g.noHub and 1 or 0
	if plan.isLoop(g.kind) then return n >= 2 + extra end
	return n >= 1 + extra
end

-- How many stops a loop of the group still needs (spec 11.38,
-- BHP-81): plan.buildable's count for a loop (two besides the hub, three
-- for a group that does not stop at the hub) less the group's stops; 0
-- when it has enough, whatever its kind now. Nil, junk: 0.
function plan.loopNeed(state, g)
	if type(state) ~= "table" or type(state.stops) ~= "table" or type(g) ~= "table" then return 0 end
	local need = (g.noHub and 3 or 2) - #plan.groupStops(state, g.id)
	return need > 0 and need or 0
end

-- The kind of a group whose kind follows its stops (g.kindAuto, spec
-- 11.64, 11.86): a loop one way with enough stops for one (plan.buildable's
-- counts: two besides the hub, three for a group that does not stop at the
-- hub), as an out-and-back is seldom wanted then; out-and-back with too few
-- for a loop but enough for one. With too few for that too it keeps its kind,
-- so a line of one stop in the game does not read as changed at the open.
-- Only the first group of a town with no lines (first: g.kindFirst when not
-- given) is a loop then (spec 11.61), so the build still names the stops it
-- lacks (spec 11.38 2). With the player's setting to keep out-and-backs
-- (plan.staysP2p, spec 11.90) one stays one, but for that first group. was:
-- the kind the group had (g.kind when not given). Returns the kind, the
-- stops and the stops a loop needs.
function plan.autoKindOf(state, g, first, was)
	if first == nil then first = g.kindFirst end
	was = was or g.kind
	local n = #plan.groupStops(state, g.id)
	local extra = g.noHub and 1 or 0
	local kind = "loop1"
	if n < 1 + extra then
		kind = first and "loop1" or was
	elseif n < 2 + extra then
		kind = "p2p"
	elseif was == "p2p" and not first and plan.staysP2p() then
		kind = "p2p"
	end
	return kind, n, 2 + extra
end

-- Whether an out-and-back stays one when it gets enough stops for a loop:
-- the player's setting (settings.lua), put in by model.lua.
function plan.staysP2p() return false end

-- The out-and-backs that setting kept, with enough stops for a loop, keep
-- their kind from now on (spec 11.90): plan.autoKind runs on any change of
-- the plan, also when a group is only chosen, and would turn them later
-- without a word. Returns how many. Nil, junk: 0.
function plan.keepP2p(state)
	local n = 0
	if type(state) ~= "table" or type(state.groups) ~= "table" or type(state.stops) ~= "table" then return n end
	for _, g in ipairs(state.groups) do
		if type(g) == "table" and g.kindAuto and g.kind == "p2p" and plan.loopNeed(state, g) == 0 then
			g.kindAuto, g.kindFirst = nil, nil
			n = n + 1
		end
	end
	return n
end

-- What a group's kind leaves to go back to (g.loopKind, g.loopOrder, spec
-- 11.96), told wherever a kind is seen or set: a loop with enough stops is
-- the loop it is from now on. An out-and-back that was built, read or chosen
-- (own) was no loop.
function plan.noteKind(state, g, own)
	if plan.isLoop(g.kind) then
		if plan.loopNeed(state, g) == 0 then g.loopKind, g.loopOrder = g.kind, nil end
	elseif own then
		g.loopKind, g.loopOrder = nil, nil
	end
end

-- The marks of a group whose lines are in the game, read or just built (spec
-- 11.86): the kind of an out-and-back with too few stops for a loop follows
-- its stops from now on. A loop, and an out-and-back the player has with
-- enough stops for a loop, keep theirs; a loop short of stops is out-and-back
-- till it has them again (g.loopKind, spec 11.96). The same after a build as
-- when the planner is opened again.
function plan.markKind(state, g)
	g.kindAuto = (g.kind == "p2p" and plan.loopNeed(state, g) > 0) or nil
	g.kindFirst = nil
	plan.noteKind(state, g, true)
end

local function copyList(list)
	local out = {}
	for i, v in ipairs(list) do out[i] = v end
	return out
end

-- The order a loop short of stops had with them (g.loopOrder) given back,
-- when the group has those stops again. Stops out of the group's lines that
-- keep their place (plan.keepsPlace) are neither here nor there, and keep it.
-- Other stops: the order stays, and plan.tidyOrders puts them in.
local function giveOrderBack(state, g)
	local was = g.loopOrder
	if type(was) ~= "table" then return end
	if was.auto then
		g.order, g.put = nil, nil
		return
	end
	local left, n = {}, 0
	for _, s in ipairs(plan.groupStops(state, g.id)) do
		left[s.id] = true
		n = n + 1
	end
	for _, id in ipairs(was.ids) do
		if left[id] then
			left[id] = nil
			n = n - 1
		elseif not plan.keepsPlace(state, g, plan.stop(state, id)) then
			return
		end
	end
	if n > 0 then return end
	g.order = copyList(was.ids)
	g.put = was.put and copyList(was.put) or nil
end

-- Sets the kind of each group whose kind its stops decide: one that was a
-- loop with enough of them (g.loopKind, spec 11.96) is that loop, or out-and-
-- back with too few for a loop, whatever the setting for out-and-backs says
-- (it never was the player's out-and-back); one marked kindAuto as
-- plan.autoKindOf says. Returns
-- the changes, { {group, from, to, stops, need} }, appended to
-- state.kindLog too when the window gives one for a change (model.act: its
-- trace lines). Nil, junk: {}.
function plan.autoKind(state)
	local out = {}
	if type(state) ~= "table" or type(state.groups) ~= "table" or type(state.stops) ~= "table" then return out end
	for _, g in ipairs(state.groups) do
		if type(g) == "table" then
			local enough = plan.loopNeed(state, g) == 0
			if not (enough and plan.isLoop(g.kind)) and (g.kindAuto or g.loopKind) then
				local kind, n, need = plan.autoKindOf(state, g)
				if g.loopKind and enough then kind = g.loopKind end
				-- (before plan.tidyOrders takes the stop that left out of it)
				if g.loopKind and plan.isLoop(g.kind) and g.loopOrder == nil then
					g.loopOrder = type(g.order) == "table" and { ids = copyList(g.order),
						put = type(g.put) == "table" and copyList(g.put) or nil } or { auto = true }
				end
				if g.kind ~= kind then
					out[#out + 1] = { group = g.id, from = g.kind, to = kind, stops = n, need = need }
					g.kind = kind
				end
			end
			if enough and plan.isLoop(g.kind) then giveOrderBack(state, g) end
			plan.noteKind(state, g)
		end
	end
	local log = state.kindLog
	if type(log) == "table" then
		for _, c in ipairs(out) do log[#log + 1] = c end
	end
	return out
end

-- The loops the build button leaves out for want of stops (spec 11.38 2):
-- { {group = g, need = n} } in the plan's order. A group the build would
-- not touch anyway (built as it is) is not named, nor one with no stop
-- left (a fresh #1, a group emptied: "変更はありません" as before). Nil,
-- junk: {}.
function plan.shortLoops(state)
	local out = {}
	if type(state) ~= "table" or type(state.groups) ~= "table" or type(state.stops) ~= "table" then return out end
	for _, g in ipairs(state.groups) do
		if type(g) == "table" and plan.isLoop(g.kind) and #plan.groupStops(state, g.id) > 0 then
			local need = plan.loopNeed(state, g)
			if need > 0 and plan.status(state, g) ~= "built" then out[#out + 1] = { group = g, need = need } end
		end
	end
	return out
end

-- How many groups the build button would make anew and how many it would
-- rebuild. relay: { [gid] = true } of built groups it rewrites all the
-- same (spec 4.5, 11.50: a tram group whose track is cut, model.
-- relayGroups; the plan does not know the game's problems), counted as
-- rebuilt; nil: none. skip: { [gid] = true } of groups it leaves out (a
-- tram group on 標準 with a leg without track, spec 3.9, 4.5, 11.51:
-- model.buildBlock); nil: none.
function plan.buildCounts(state, relay, skip)
	local new, rebuild = 0, 0
	for _, g in ipairs(state.groups) do
		if plan.buildable(state, g) and not (type(skip) == "table" and skip[g.id] == true) then
			local st = plan.status(state, g)
			if st == "new" then
				new = new + 1
			elseif st == "changed" or (type(relay) == "table" and relay[g.id] == true) then
				rebuild = rebuild + 1
			end
		end
	end
	return new, rebuild
end

local function freeColor(state)
	local used = {}
	for _, g in ipairs(state.groups) do used[g.color] = true end
	for c = 1, plan.COLORS do
		if not used[c] then return c end
	end
	return (#state.groups % plan.COLORS) + 1
end

-- mode: "tram" for a tram group; anything else, a bus group (plan.mode).
function plan.newGroupRecord(state, kind, name, mode)
	local id = state.nextGroup
	state.nextGroup = id + 1
	local g = { id = id, name = name or ("#" .. (id + 1)), color = freeColor(state),
		kind = kind or "p2p", mode = mode == "tram" and "tram" or nil, veh = plan.DEFAULT_VEH, lines = {},
		route = plan.newRoute(state) }
	state.groups[#state.groups + 1] = g
	return g
end

-- Groups without stops go away, except the current one and those with
-- lines in the game (their lines would be lost to the plan). When none is
-- left, a fresh first group is made, a tram group when mode is "tram"
-- (spec 11.22: the town has a tram depot, model.firstMode). mode: given,
-- else state.firstMode, which the window sets for one change only
-- (model.act: the many changes that end here need not pass it on), else
-- a bus group. Its kind follows its stops (kindFirst, spec 11.64) when the
-- window says the town has no lines (state.firstAuto, given as firstMode);
-- not told, it has none (a loop one way stays one: what it was before).
function plan.pruneEmpty(state, mode)
	mode = mode or state.firstMode
	local keep = {}
	for _, g in ipairs(state.groups) do
		local has = false
		for _, s in ipairs(state.stops) do
			if plan.inGroup(s, g.id) and plan.counts(s) then
				has = true
				break
			end
		end
		if has or g.id == state.current or g.built then keep[#keep + 1] = g end
	end
	state.groups = keep
	if #state.groups == 0 then
		local g = { id = state.nextGroup, name = "#1", color = plan.NEUTRAL, kind = "loop1",
			mode = mode == "tram" and "tram" or nil, veh = plan.DEFAULT_VEH, lines = {},
			route = plan.newRoute(state), kindAuto = state.firstAuto == true or nil,
			kindFirst = state.firstAuto == true or nil }
		state.nextGroup = state.nextGroup + 1
		state.groups[1] = g
		state.current = g.id
	end
	plan.tidyOrders(state)
end

-- One stop per entity in the game: a plan saved with a placed stop twice
-- (BHP-36: its own n<k> and the g<entity> an option press added after a
-- reopen) keeps the first one and drops the later ones. The first is the
-- stop as it was placed (the hub, the hand orders and the exclusions were
-- set on it before the copy came); whatever pointed at a dropped id points
-- at the kept one. An exclusion by hand on either stays, as does kept (the
-- player saw both on the map and could not tell them apart). Only stops in
-- the game (phys) with an entity: a stop to place has none. Not an Undo
-- step: it is how the plan is read. Returns how many stops were dropped.
function plan.mergeTwins(state)
	if type(state) ~= "table" or type(state.stops) ~= "table" then return 0 end
	local first, to, keep, n = {}, {}, {}, 0
	for _, s in ipairs(state.stops) do
		local a = s.phys and s.entity ~= nil and first[s.entity] or nil
		if a then
			local byHand = (a.excluded and not a.cargoOut) or (s.excluded and not s.cargoOut)
			if byHand then
				a.excluded, a.cargoOut = true, nil
			elseif s.excluded and not a.excluded then
				a.excluded, a.cargoOut = true, s.cargoOut
			end
			a.kept = (a.kept or s.kept) and true or nil
			a.erase = a.erase or s.erase
			if a.group == nil then a.group = s.group end
			to[s.id] = a.id
			n = n + 1
		else
			if s.phys and s.entity ~= nil then first[s.entity] = s end
			keep[#keep + 1] = s
		end
	end
	if n == 0 then return 0 end
	state.stops = keep
	local function ids(list)
		if type(list) ~= "table" then return list end
		local out, seen = {}, {}
		for _, id in ipairs(list) do
			id = to[id] or id
			if not seen[id] then
				seen[id] = true
				out[#out + 1] = id
			end
		end
		return out
	end
	local h = state.hub
	if type(h) == "table" and h.kind == "stop" and to[h.id] then h.id = to[h.id] end
	-- the groups come from the game's lines at each open (model.readGroups);
	-- a window's form may carry them, so their ids move too
	for _, g in ipairs(state.groups or {}) do
		g.order, g.builtOrder, g.put = ids(g.order), ids(g.builtOrder), ids(g.put)
		if type(g.loopOrder) == "table" then g.loopOrder.ids, g.loopOrder.put = ids(g.loopOrder.ids), ids(g.loopOrder.put) end
		if type(g.start) == "table" and to[g.start.stop] then g.start.stop = to[g.start.stop] end
		local o = g.origin
		if type(o) == "table" then
			o.order = ids(o.order)
			for from, into in pairs(to) do
				if o.hub == "stop" .. from then o.hub = "stop" .. into end
			end
		end
	end
	return n
end

-- The group a stop that comes into the plan joins (a new stop of an
-- option, a stop the town got since): the first group while the town has
-- no lines (at first every stop is in group 1, a loop, so the
-- first press makes the loop), none once it has some (the player puts it into
-- a group on the map: the lines are theirs to arrange, no draft rearranges
-- them). hasLines: the town has lines (model.hasLines); a plan with a built
-- group always does.
function plan.newStopGroup(state, hasLines)
	if hasLines or plan.anyBuilt(state) then return nil end
	local g = state.groups[1]
	return g and g.id or nil
end

-- A fresh plan.
--   placed: the option's new stops, { {x, y, name, cap} }
--   existing: stops already in the town, { {id, x, y, name, entity, cap,
--     terminal, mx, my, cx, cy, areas, tramOnly} } (a terminal: its
--     station's middle, mx, my; cx, cy where its mark is drawn, areas the
--     circles its range is counted through, read.stations)
--   hub: {kind, id} or nil
--   hasLines: the town has lines already: no stop joins the first group
--     (plan.newStopGroup); without, every stop does, so building the first
--     group, a loop one way (spec 11.61), makes the town's first loop, one
--     line
--   firstMode: "tram" makes the first group a tram group (spec 11.22: the
--     town has a tram depot, model.firstMode); else a bus group
-- Without lines the first group's kind follows its stops (kindAuto,
-- plan.autoKind, spec 11.64): out-and-back while they are too few for a
-- loop.
function plan.fresh(town, option, placed, existing, hub, hasLines, firstMode)
	local state = { town = town, option = option or 2, hub = hub, stops = {}, groups = {},
		current = 0, nextGroup = 1, nextStop = 1 }
	state.groups[1] = { id = 0, name = "#1", color = plan.NEUTRAL, kind = "loop1",
		mode = firstMode == "tram" and "tram" or nil, veh = plan.DEFAULT_VEH, lines = {},
		route = plan.newRoute(state), kindAuto = (not hasLines) or nil, kindFirst = (not hasLines) or nil }
	local group = plan.newStopGroup(state, hasLines)
	for _, p in ipairs(placed or {}) do
		local id = "n" .. state.nextStop
		state.nextStop = state.nextStop + 1
		state.stops[#state.stops + 1] = { id = id, x = p.x, y = p.y, name = p.name or id,
			group = group, excluded = false, phys = false, existing = false, cap = p.cap or 0, visit = p.visit, edge = p.edge }
	end
	for _, e in ipairs(existing or {}) do
		state.stops[#state.stops + 1] = { id = e.id, x = e.x, y = e.y, name = e.name or e.id,
			group = group, excluded = false, phys = true, existing = true, entity = e.entity, cap = e.cap or 0, visit = e.visit,
			terminal = e.terminal, mx = e.mx, my = e.my, cx = e.cx, cy = e.cy, areas = e.areas, boxes = e.boxes,
			tramOnly = e.tramOnly }
		plan.settleTramOnly(state, state.stops[#state.stops])
	end
	plan.autoKind(state)
	return state
end

-- The stops in the game that are in no group (not excluded, not the hub)
-- and that no line of the player stops at: the lines tab asks the player
-- to put them into one (its yellow row). A stop not placed yet is not
-- counted: the lines tab works with the placed stops only. served: {
-- [station group] = true } of the stops a line of the player stops at (nil:
-- none); such a stop is the player's own network, not a stop left over,
-- and yellow is only for what the player can act on.
function plan.unsorted(state, served)
	local out = {}
	if type(state) ~= "table" then return out end
	local hubId = plan.hubStopId(state)
	for _, s in ipairs(state.stops or {}) do
		if s.phys and not s.excluded and s.id ~= hubId and not plan.inAnyGroup(state, s)
			and not (served and s.entity ~= nil and served[s.entity]) then
			out[#out + 1] = s
		end
	end
	return out
end

-- Whether a stop is still to place: not in the game, and not excluded. One
-- moved is placed also when excluded: the exclusion is the plan's, the stop
-- stays in the game.
function plan.comes(s)
	return not s.phys and (not s.excluded or s.from ~= nil)
end

-- The stops the stops tab's button places: in the plan, not in the game yet
-- (also those of no group), and the new places of the ones moved.
function plan.toPlace(state)
	local out = {}
	for _, s in ipairs(state.stops or {}) do
		if plan.comes(s) then out[#out + 1] = s end
	end
	return out
end

-- Which stop of the game a mark is about: { entity, x, y }, the station
-- group and where the middle of its platforms was when it was marked (nil
-- without one). The number alone does not say: the game may give it to
-- another stop once this one is gone.
function plan.markPlace(s)
	if s.from then return { entity = s.from.entity, x = s.from.cx or s.from.x, y = s.from.cy or s.from.y } end
	if s.erase and s.phys then return { entity = s.entity, x = s.erase.x, y = s.erase.y } end
	return nil
end

-- How far (m) the stop may be from there and still be the one marked
plan.MARK_NEAR = 5
function plan.isMarked(at, x, y)
	return (x - at.x) ^ 2 + (y - at.y) ^ 2 <= plan.MARK_NEAR * plan.MARK_NEAR
end

-- The stops in the game the button deletes, and those it moves.
function plan.toErase(state)
	local out = {}
	for _, s in ipairs(state.stops or {}) do
		if s.erase and s.phys then out[#out + 1] = s end
	end
	return out
end
function plan.toMove(state)
	local out = {}
	for _, s in ipairs(state.stops or {}) do
		if s.from and not s.phys then out[#out + 1] = s end
	end
	return out
end

-- Whether the button is to delete or move the stop: only taking the mark
-- back changes it then.
local function marked(s) return s.erase ~= nil or s.from ~= nil end

-- How many stops of the groups the build button would build are not placed
-- yet: the build places none (the stops tab does), so it waits for them.
function plan.unplacedInBuild(state)
	local n = 0
	for _, g in ipairs(state.groups or {}) do
		if plan.buildable(state, g) and plan.status(state, g) ~= "built" then
			for _, s in ipairs(plan.groupStops(state, g.id)) do
				if not s.phys then n = n + 1 end
			end
		end
	end
	return n
end

------------------------------------------------------------------------
-- Changes (each returns true when it changed something)
------------------------------------------------------------------------

-- A stop the player takes back into the plan (any of the ways below): one
-- the planner had excluded for its cargo stays in from now on (kept), so
-- the next open does not take it out again.
-- Every stop the player puts back is kept, not only one the planner took
-- out for its cargo: a stop excluded by hand that only trucks stop at by
-- now has no cargoOut, and without kept the next open excluded it again
-- (plan.excludeCargo), though the player had put it back.
local function backIn(s)
	if s.excluded then s.kept = true end
	s.cargoOut = nil
	s.excluded = false
end

-- The menu's "put into the current group" (spec 11.9: a click on the map
-- only chooses a group now: a click that moves a stop
-- between groups is a surprise, so adding it to the group is the menu's): the
-- stop joins the current group (also an excluded or an unsorted existing
-- stop). It moves: it leaves the group it was in, and a stop of two game
-- lines leaves both (one group per stop, as before the groups were read from
-- the game). Nothing for a stop in the current group only, nor for the hub's.
-- Its place in the line: plan.tidyOrders.
-- Nor a tram-only stop into a bus group (spec 11.75; model.join says so).
function plan.join(state, id)
	if not plan.canJoin(state, id) or plan.joinRefused(state, id) then return false end
	local s = plan.stop(state, id)
	s.group = state.current
	s.alsoIn = nil
	backIn(s)
	plan.pruneEmpty(state)
	return true
end

-- A group whose lines the build just made or wrote again (list: its first
-- line's stops in order) keeps that order as its own: what
-- model.readGroups gives it when the planner is opened again, so an edit
-- after the build does the same in both (BHP-115: the plan as built, the
-- order of the stops it had stays; left on the automatic
-- order, the next edit worked the whole order out again). Automatic again
-- only by the player's own press (plan.autoOrder), until the next build.
-- An order set already stays as it is: the lines were made by it, and it
-- holds the places of stops out of it for now (plan.keepsPlace).
function plan.takeLineOrder(g, list)
	local ids, own = {}, {}
	for i, s in ipairs(type(list) == "table" and list or {}) do ids[i], own[i] = s.id, s.id end
	g.builtOrder, g.put = ids, nil
	if g.order == nil and #own > 0 then g.order = own end
end

-- The group's placed stops in its hand order, without stop id: the stops
-- its line runs to, among which id is put (plan.putAt).
function plan.orderOthers(state, g, id)
	local out = {}
	for _, s in ipairs(plan.handOrder(state, g) or {}) do
		if s.phys and s.id ~= id then out[#out + 1] = s end
	end
	return out
end

-- Puts stop id of the group's hand order before others[at] (at 1 ..
-- #others; past them, or no number: the end). The rest keeps its order,
-- the places of excluded stops and stops still to place too. Returns
-- whether the order changed.
function plan.putAt(g, id, others, at)
	if type(g) ~= "table" or type(g.order) ~= "table" then return false end
	local before = type(at) == "number" and others[at] or nil
	local out, put = {}, false
	for _, x in ipairs(g.order) do
		if before and x == before.id then
			out[#out + 1] = id
			put = true
		end
		if x ~= id then out[#out + 1] = x end
	end
	if not put then out[#out + 1] = id end
	local changed = table.concat(out, ",") ~= table.concat(g.order, ",")
	g.order = out
	return changed
end

-- Whether plan.join would change stop id (the menu shows its entry only
-- then): a stop of the plan, not the hub's, not in the current group
-- alone (an excluded one counts as out), with a current group.
function plan.canJoin(state, id)
	local s = plan.stop(state, id)
	if not s or marked(s) or s.id == plan.hubStopId(state) then return false end
	if not s.excluded and s.group == state.current and s.alsoIn == nil then return false end
	return plan.group(state, state.current) ~= nil
end

-- A stop whose first group (s.group) is gone from the plan: the first in the
-- list of the groups it is still in (alsoIn) takes the place, as plan.leave
-- does it. Returns whether it has a group of the plan.
local function firstGroup(state, s)
	if plan.group(state, s.group) then return true end
	local gid = plan.groupsOf(state, s)[1]
	if gid == nil then return false end
	s.group = gid
	s.alsoIn[gid] = nil
	if next(s.alsoIn) == nil then s.alsoIn = nil end
	return true
end

-- The menu's "also add to the current group" (spec 11.80): the stop joins
-- the current group and stays in the ones it is in, as a stop two game lines
-- share is read (alsoIn). The others keep their stops, so nothing of them
-- changes, not even what the build would make. Its place in the line:
-- plan.tidyOrders, as join's.
function plan.share(state, id)
	if not plan.canShare(state, id) or plan.joinRefused(state, id) then return false end
	local s = plan.stop(state, id)
	firstGroup(state, s)
	if type(s.alsoIn) ~= "table" then s.alsoIn = {} end
	s.alsoIn[state.current] = true
	plan.pruneEmpty(state)
	return true
end

-- Whether plan.share would change stop id (the menu shows its entry only
-- then): one join would take (plan.canJoin) that is in another group and not
-- in the current one. Not an excluded one (canJoin takes it: join puts it
-- back into the plan), nor the stop the current group's lines start at:
-- they stop there already.
function plan.canShare(state, id)
	local s = plan.stop(state, id)
	if not s or s.excluded or not plan.canJoin(state, id) then return false end
	local g = plan.group(state, state.current)
	if plan.inGroup(s, g.id) or s.id == plan.groupHubId(state, g) then return false end
	return #plan.groupsOf(state, s) > 0
end

-- Whether stop id cannot be put into the current group because only trams
-- stop there and the group is a bus group (spec 11.75). The menu keeps its
-- entries (plan.canJoin, plan.canShare), whose press tells the player why.
function plan.joinRefused(state, id)
	local s = plan.stop(state, id)
	return s ~= nil and s.tramOnly == true and plan.mode(plan.group(state, state.current)) ~= "tram"
end

-- Double click (or the menu): a new group with this stop, which becomes the
-- current group. mode: "tram" for a tram group (spec 11.22: the town has a
-- tram depot, model.firstMode), else a bus group; a tram-only stop's is a
-- tram group whatever the town has (spec 11.75). Out-and-back, and a loop one
-- way once it has the stops for one (kindAuto, spec 11.86).
function plan.newGroupFrom(state, id, mode)
	local s = plan.stop(state, id)
	if not s or marked(s) or s.id == plan.hubStopId(state) then return false end
	local g = plan.newGroupRecord(state, "p2p", nil, s.tramOnly and "tram" or mode)
	g.kindAuto = true
	s.group = g.id
	s.alsoIn = nil
	backIn(s)
	state.current = g.id
	plan.pruneEmpty(state)
	return true
end

-- The lines tab's menu "take it out of this group" (spec 3.3: excluding
-- is for the coverage plan and the stops tab, and in
-- this menu it was easily taken wrong): the stop leaves the
-- current group only. A stop of other groups too (alsoIn) stays in them,
-- the first of them in the list's order becoming its group; a stop of no
-- other group is in no group then (the lines tab's yellow row). Its hand
-- order place goes (plan.tidyOrders: it is not excluded), so joining again
-- puts it where any new stop goes. A built group reads "changed" until it
-- is built again.
function plan.leave(state, id)
	if not plan.canLeave(state, id) then return false end
	local s = plan.stop(state, id)
	local gid = state.current
	if type(s.alsoIn) == "table" then s.alsoIn[gid] = nil end
	if s.group == gid then
		s.group = nil
		for _, g in ipairs(state.groups) do
			if type(s.alsoIn) == "table" and s.alsoIn[g.id] then
				s.group = g.id
				s.alsoIn[g.id] = nil
				break
			end
		end
	end
	if type(s.alsoIn) == "table" and next(s.alsoIn) == nil then s.alsoIn = nil end
	plan.pruneEmpty(state)
	return true
end

-- Whether plan.leave would change stop id (the menu shows its entry only
-- then): a stop of the current group, not excluded (the lines tab shows no
-- menu on one), not the plan's hub nor the group's own start (as join
-- refuses the hub: neither is a stop the group's lines run to in turn).
function plan.canLeave(state, id)
	local s = plan.stop(state, id)
	if not s or s.excluded then return false end
	local g = plan.group(state, state.current)
	if not g or not plan.inGroup(s, g.id) then return false end
	return s.id ~= plan.hubStopId(state) and s.id ~= plan.groupHubId(state, g)
end

function plan.exclude(state, id)
	local s = plan.stop(state, id)
	if not s or s.excluded or marked(s) or s.id == plan.hubStopId(state) then return false end
	-- excluded in the window: out of its group's lines too, even when a game
	-- line read it in (lineIn: only an exclusion made before the open counts
	-- for the coverage plan alone)
	s.excluded, s.lineIn = true, nil
	plan.pruneEmpty(state)
	return true
end

------------------------------------------------------------------------
-- The stops placed by hand
------------------------------------------------------------------------

-- The player put a stop near a place deleted before: the place is no more
-- one to keep away from. keep: fn(place) -> true for one that stays all the
-- same, or nil.
local function forgetErased(state, x, y, keep)
	if type(state.erased) ~= "table" then return end
	local left = {}
	for _, p in ipairs(state.erased) do
		if (p.x - x) ^ 2 + (p.y - y) ^ 2 > hand.FORGET_M * hand.FORGET_M or (keep and keep(p)) then left[#left + 1] = p end
	end
	state.erased = #left > 0 and left or nil
end

local function placed(at)
	return type(at) == "table" and type(at.x) == "number" and type(at.y) == "number"
end

-- The lowest number no stop to place has ("n<k>"), nor one gone (goneIds)
function plan.freeNumber(state)
	local k, gone = 1, state.goneIds or {}
	while plan.stop(state, "n" .. k) or gone["n" .. k] do k = k + 1 end
	return k
end

-- A new stop to place where the player points: at = { x, y, edge, param,
-- cap, visit }. Its number is the lowest free one, as an option's new stop.
-- It joins as any stop new to the plan (plan.newStopGroup). Returns
-- whether it was added, and its id. keepErased: forgetErased's keep.
function plan.addStop(state, at, nameFor, hasLines, keepErased)
	if not placed(at) then return false end
	local k = plan.freeNumber(state)
	local id = "n" .. k
	-- an order that still keeps a place for a stop of this id long gone
	-- would give it to the new one
	for _, g in ipairs(state.groups or {}) do plan.dropFromOrder(g, id) end
	state.stops[#state.stops + 1] = { id = id, x = at.x, y = at.y, name = nameFor and nameFor(k) or id,
		group = plan.newStopGroup(state, hasLines), excluded = false, phys = false, existing = false,
		cap = at.cap or 0, visit = at.visit, hand = true, edge = at.edge, param = at.param }
	state.nextStop = math.max(state.nextStop or 1, k + 1)
	forgetErased(state, at.x, at.y, keepErased)
	plan.tidyOrders(state)
	return true, id
end

-- Why a stop in the game can be neither moved nor deleted as it stands
-- there: "building" (a station building's; a tram-only stop, which this
-- planner cannot lay again), "split" (its platforms are on two streets: it
-- goes with one street laid again); nil when it can.
local function fixedWhy(s)
	if s.terminal or s.tramOnly then return "building" end
	local edge = nil
	for _, b in ipairs(type(s.boxes) == "table" and s.boxes or {}) do
		if b.edge ~= nil then
			if edge ~= nil and b.edge ~= edge then return "split" end
			edge = b.edge
		end
	end
	return nil
end

-- Why a stop cannot be taken up with the mouse, or nil: "none" (no such
-- stop), "marked" (to delete), "excluded" (one still to place: it only
-- marks a place), for one in the game "hub", "building", "split". The hub
-- still to place can. Not here: a line that stops there (the window reads
-- the game's, model.holdRefused).
function plan.relocateRefused(state, id)
	local s = plan.stop(state, id)
	if not s then return "none" end
	if s.erase then return "marked" end
	if s.phys then return s.id == plan.hubStopId(state) and "hub" or fixedWhy(s) end
	if s.existing then return "none" end
	if s.excluded and not s.from then return "excluded" end
	return nil
end
function plan.canRelocate(state, id) return plan.relocateRefused(state, id) == nil end

-- What a moved stop is in the game (s.from), and the rest of it that goes
-- with the place
local FROM = { "entity", "x", "y", "cx", "cy", "areas", "boxes", "existing", "cap", "visit", "edge" }

-- A stop put elsewhere: the same stop (id, name, group, order, hub). The
-- place it leaves is not one to keep away from: the player wanted this
-- stop there, not none here. false for the place it has. One in the game
-- stays there till the stops tab's button; put back within SAME_PLACE of it
-- it is not moved any more.
function plan.relocateStop(state, id, at)
	if not plan.canRelocate(state, id) or not placed(at) then return false end
	local s = plan.stop(state, id)
	if s.x == at.x and s.y == at.y then return false end
	local f = s.from
	if f and ((f.cx or f.x) - at.x) ^ 2 + ((f.cy or f.y) - at.y) ^ 2 <= plan.SAME_PLACE * plan.SAME_PLACE then
		return plan.unmove(state, id)
	end
	if s.phys then
		s.from = {}
		for _, k in ipairs(FROM) do s.from[k] = s[k] end
		s.phys, s.existing, s.entity = false, false, nil
		s.cx, s.cy, s.areas, s.boxes = nil, nil, nil, nil
	end
	s.x, s.y, s.edge, s.param, s.hand = at.x, at.y, at.edge, at.param, true
	s.cap, s.visit = at.cap or s.cap, at.visit
	forgetErased(state, at.x, at.y)
	plan.tidyOrders(state)
	return true
end

-- Why a stop has no delete: "hub", "none" (no such stop), "marked" (it is
-- to be deleted), "moved" (its menu takes the move back), "building",
-- "split" (fixedWhy); nil when it can go. Not here: a line that stops there
-- (model.eraseRefused).
function plan.eraseRefused(state, id)
	local s = plan.stop(state, id)
	if not s then return "none" end
	if s.erase then return "marked" end
	if s.from then return "moved" end
	if s.phys and s.terminal then return "building" end
	if s.id == plan.hubStopId(state) then return "hub" end
	return s.phys and fixedWhy(s) or nil
end

-- A stop's id out of the order a loop short of stops had (g.loopOrder):
-- the id may go to another stop, which is not to take its place
local function dropFromLoopOrder(g, keep)
	local was = g.loopOrder
	if type(was) ~= "table" then return end
	for _, k in ipairs({ "ids", "put" }) do
		if type(was[k]) == "table" then
			local left = {}
			for _, x in ipairs(was[k]) do
				if keep(x) then left[#left + 1] = x end
			end
			was[k] = left
		end
	end
end

-- A stop's id out of a group's hand order
function plan.dropFromOrder(g, id)
	dropFromLoopOrder(g, function(x) return x ~= id end)
	for _, k in ipairs({ "order", "put" }) do
		if type(g[k]) == "table" then
			local keep = {}
			for _, x in ipairs(g[k]) do
				if x ~= id then keep[#keep + 1] = x end
			end
			g[k] = #keep > 0 and keep or nil
		end
	end
end

local function takeOut(state, id)
	for i, s in ipairs(state.stops) do
		if s.id == id then
			table.remove(state.stops, i)
			break
		end
	end
	for _, g in ipairs(state.groups or {}) do plan.dropFromOrder(g, id) end
end

local function eraseAt(state, s)
	state.erased = type(state.erased) == "table" and state.erased or {}
	state.erased[#state.erased + 1] = { x = s.cx or s.x, y = s.cy or s.y }
end

local function takeOff(state, s)
	eraseAt(state, s)
	takeOut(state, s.id)
	plan.pruneEmpty(state)
	return true
end

-- A stop to place taken off the plan (excluded ones too). Its place is
-- remembered, so an option's press puts no stop back there. One in the
-- game is only marked: the stops tab's button deletes it.
function plan.eraseStop(state, id)
	if plan.eraseRefused(state, id) then return false end
	local s = plan.stop(state, id)
	if not s.phys then return takeOff(state, s) end
	s.erase = { excluded = s.excluded == true, kept = s.kept, cargoOut = s.cargoOut, lineIn = s.lineIn,
		x = s.cx or s.x, y = s.cy or s.y }
	s.excluded, s.cargoOut, s.lineIn = true, nil, nil
	plan.pruneEmpty(state)
	return true
end

-- The game has deleted it.
function plan.eraseDone(state, id)
	local s = plan.stop(state, id)
	if not s or not s.erase then return false end
	return takeOff(state, s)
end

-- The station group a stop of the plan has in the game (one moved: where it
-- still stands), nil for one to place.
function plan.groupInGame(s)
	if s.from then return s.from.entity end
	return s.phys and s.entity or nil
end

-- The stops deleted in the game (gone: { [station group] = true }) off the
-- plan, one moved with the place it was to go to. Where they stood is
-- remembered as a deleted stop's (one moved: where it was, not the new
-- place), so an option puts none back there. A hub among them is no hub any
-- more, and a group whose lines started at one starts at the plan's hub: the
-- window chooses a hub after this and tidies the orders again. The marks, the
-- groups and the other stops stay. Not an Undo step. Returns { stops (the
-- ids, in the plan's order), groups (those that had one, or started at one),
-- hub (whether it was the hub) }, or nil when the plan has none of them.
function plan.dropGone(state, gone)
	local out, inGroups, list = { stops = {}, groups = {}, hub = false }, {}, {}
	local h, hubId = state.hub, plan.hubStopId(state)
	if h and h.kind == "cand" and gone[h.id] then out.hub = true end
	for _, s in ipairs(state.stops) do
		local e = plan.groupInGame(s)
		if e ~= nil and gone[e] then list[#list + 1] = s end
	end
	for _, s in ipairs(list) do
		out.stops[#out.stops + 1] = s.id
		if s.id == hubId then out.hub = true end
		for _, gid in ipairs(plan.groupsOf(state, s)) do inGroups[gid] = true end
	end
	local starts = {}
	for _, g in ipairs(state.groups) do
		if type(g.start) == "table" and g.start.group ~= nil and gone[g.start.group] then
			starts[#starts + 1] = g
			inGroups[g.id] = true
		end
		if inGroups[g.id] then out.groups[#out.groups + 1] = g.id end
	end
	if #list == 0 and #starts == 0 and not out.hub then return nil end
	state.goneIds = state.goneIds or {}
	for _, s in ipairs(list) do
		eraseAt(state, s.from or s)
		state.goneIds[s.id] = true
		takeOut(state, s.id)
	end
	for _, g in ipairs(starts) do g.start = nil end
	if out.hub then state.hub = nil end
	plan.pruneEmpty(state)
	return out
end

-- Why the mark of a stop to delete or to move cannot be taken back: "taken"
-- when its street in the game has got another stop to place since (as
-- plan.restoreRefused; streetOf as there, given the stop as the game has it).
function plan.unmarkRefused(state, id, streetOf)
	local s = plan.stop(state, id)
	if not s or not marked(s) then return nil end
	streetOf = streetOf or function(x) return x.edge ~= nil and { id = x.edge } or nil end
	local e = streetOf(s.from and plan.inGame(s) or s)
	if not e or e.id == nil then return nil end
	for _, o in ipairs(state.stops) do
		if o ~= s and plan.comes(o) then
			local oe = streetOf(o)
			if oe and oe.id == e.id then return "taken" end
		end
	end
	return nil
end

-- A moved stop as the game has it now, a table of its own.
function plan.inGame(s)
	local out = { id = s.id, name = s.name, phys = true }
	for _, k in ipairs(FROM) do out[k] = s.from[k] end
	return out
end

-- The deletion taken back: the stop as it was, in its group at its place in
-- the order (as plan.restore, its group gone too).
-- Also with its street taken when force.
function plan.unerase(state, id, hasLines, streetOf, force)
	local s = plan.stop(state, id)
	if not s or not s.erase or (not force and plan.unmarkRefused(state, id, streetOf)) then return false end
	local was = s.erase
	s.erase = nil
	s.excluded, s.kept, s.cargoOut, s.lineIn = was.excluded == true, was.kept, was.cargoOut, was.lineIn
	if s.group ~= nil and not firstGroup(state, s) then s.group = plan.newStopGroup(state, hasLines) end
	plan.settleTramOnly(state, s)
	plan.pruneEmpty(state)
	return true
end

-- The move taken back whole. Also with its street taken when force (the
-- street it was to go to is gone, model.dropLostHand).
function plan.unmove(state, id, streetOf, force)
	local s = plan.stop(state, id)
	if not s or not s.from or (not force and plan.unmarkRefused(state, id, streetOf)) then return false end
	local f = s.from
	s.from, s.hand, s.param = nil, nil, nil
	for _, k in ipairs(FROM) do s[k] = f[k] end
	s.phys, s.existing = true, f.existing == true
	plan.tidyOrders(state)
	return true
end

-- The mark taken off a stop that is not where it was marked any more, so
-- the mark is about nothing: the stop stays in the plan (the caller gives it
-- the place it has now).
function plan.dropMark(state, id, hasLines)
	local s = plan.stop(state, id)
	if not s then return false end
	if s.from then return plan.unmove(state, id, nil, true) end
	return plan.unerase(state, id, hasLines, nil, true)
end

-- A move whose new stop went in while the old one stayed: the old one back
-- in the plan as a stop of the town (f: the moved stop's from), in no group.
-- Returns its id.
function plan.leftBehind(state, f, name)
	local id = "g" .. tostring(f.entity)
	while plan.stop(state, id) do id = id .. "b" end
	local s = { id = id, name = name or id, excluded = false, phys = true }
	for _, k in ipairs(FROM) do s[k] = f[k] end
	s.existing = true
	state.stops[#state.stops + 1] = s
	return id
end

-- Hand stops whose street is gone, off the plan (ids: { [stop id] = true }):
-- the player chose that street, so none other stands for it, and the place
-- is not one to keep away from. One moved from its place in the game is
-- back there. The hub goes with its stop (the window
-- chooses one anew). Not an Undo step: it is how the plan is read. Returns
-- how many went.
function plan.dropLost(state, ids)
	local n = 0
	local hubId = plan.hubStopId(state)
	for i = #state.stops, 1, -1 do
		local s = state.stops[i]
		if ids[s.id] and s.from then
			-- (one in the game is there still: not moved any more)
			if plan.unmove(state, s.id, nil, true) then n = n + 1 end
		elseif ids[s.id] and s.hand and not s.phys then
			if s.id == hubId then state.hub = nil end
			takeOut(state, s.id)
			n = n + 1
		end
	end
	if n > 0 then plan.pruneEmpty(state) end
	return n
end

-- Why an excluded stop cannot come back into the plan: "taken" when its
-- street has got another stop since, in the game or to place (a street takes
-- one, so one of the two could never be placed); nil when it can.
-- streetOf: fn(stop) -> the street it is on ({ id, objects }) or nil, as the
-- window reads them; without it only the stops placed by hand are known to
-- share one (their edge).
function plan.restoreRefused(state, id, streetOf)
	local s = plan.stop(state, id)
	if not s or not s.excluded or marked(s) then return nil end
	streetOf = streetOf or function(x) return x.edge ~= nil and { id = x.edge } or nil end
	local e = streetOf(s)
	if not e or e.id == nil then return nil end
	-- (what is on the street of a stop in the game is that stop)
	if not s.phys and e.objects == "stop" then return "taken" end
	for _, o in ipairs(state.stops) do
		if o ~= s and plan.comes(o) then
			local oe = streetOf(o)
			if oe and oe.id == e.id then return "taken" end
		end
	end
	return nil
end

-- Back into the plan (the stop's menu, the excluded list's button; not a
-- click on the map since spec 11.13). The stop goes back to the group it was
-- in when that group is still there, at its place in the group's hand order
-- (plan.keepsPlace), or, with no place there (excluded before its line was
-- built), as any stop that comes in (plan.tidyOrders). That group gone, it is
-- in the others it was in (firstGroup). In none of them, it joins as a
-- stop new to the plan (plan.newStopGroup). The stops tab has no current
-- group to put it in. A tram-only stop comes back into tram groups only
-- (plan.settleTramOnly). Refused with another stop on its street
-- (plan.restoreRefused; streetOf as there).
function plan.restore(state, id, hasLines, streetOf)
	local s = plan.stop(state, id)
	if not s or not s.excluded or marked(s) or plan.restoreRefused(state, id, streetOf) then return false end
	backIn(s)
	if not firstGroup(state, s) then s.group = plan.newStopGroup(state, hasLines) end
	plan.settleTramOnly(state, s)
	plan.pruneEmpty(state)
	return true
end

-- The stops only cargo stops at (cargo: { [station group] = true }, from
-- game_read's cargo mark) are taken out of the plan when the plan is made
-- and each time it is read again, so trucks' stops are not in the buses'
-- lines (the stops of cargo's own lines start in the
-- excluded list). Not a stop the player put back (kept), nor the hub's. One
-- the planner took out for its cargo comes back when cargo is no longer all
-- that stops there (a bus line now stops there too), to the group it was
-- in or as a stop new to the plan. Not an Undo step: it is how the plan is
-- read. Returns how many stops changed.
function plan.excludeCargo(state, cargo, hasLines)
	if type(state) ~= "table" or type(state.stops) ~= "table" then return 0 end
	cargo = type(cargo) == "table" and cargo or {}
	local hubId = plan.hubStopId(state)
	local n = 0
	for _, s in ipairs(state.stops) do
		local only = s.entity ~= nil and cargo[s.entity] == true
		if marked(s) then
			-- (the mark says what becomes of it)
		elseif only and not s.excluded and not s.kept and s.id ~= hubId then
			s.excluded, s.cargoOut = true, true
			n = n + 1
		elseif not only and s.cargoOut then
			s.cargoOut = nil
			if s.excluded then
				s.excluded = false
				if not firstGroup(state, s) then s.group = plan.newStopGroup(state, hasLines) end
				plan.settleTramOnly(state, s)
				n = n + 1
			end
		end
	end
	if n > 0 then plan.pruneEmpty(state) end
	return n
end

-- hub = {kind = "cand", id = station group} or {kind = "stop", id = stop id}.
-- A stop that becomes the hub keeps its group but drops out of the group's
-- lines (every line starts there); it is back in them when the hub moves
-- on, at its place (plan.keepsPlace) or where a stop that comes in goes.
-- A tram-only stop is no hub (spec 11.75: the bus groups' lines could not
-- stop there), named as the stop or as its station. Nor is a train station
-- (stationKind "rail", the kind of a "cand" as the window reads it; spec
-- 11.84), also one of a mod that buses could stop at.
function plan.setHub(state, hub, stationKind)
	if type(hub) ~= "table" or (hub.kind ~= "cand" and hub.kind ~= "stop") then return false end
	if state.hub and state.hub.kind == hub.kind and state.hub.id == hub.id then return false end
	if hub.kind == "cand" and stationKind == "rail" then return false end
	if hub.kind == "stop" then
		local s = plan.stop(state, hub.id)
		if not s or s.excluded or marked(s) then return false end
	end
	for _, s in ipairs(state.stops or {}) do
		if s.tramOnly and ((hub.kind == "stop" and s.id == hub.id) or (hub.kind == "cand" and s.entity == hub.id)) then
			return false
		end
	end
	state.hub = { kind = hub.kind, id = hub.id }
	plan.pruneEmpty(state)
	return true
end

-- The groups stop s is in (its group and those of alsoIn: a stop two game
-- lines share), in the list's order; {} for none.
function plan.groupsOf(state, s)
	local out = {}
	if type(s) ~= "table" then return out end
	for _, g in ipairs(state.groups or {}) do
		if plan.inGroup(s, g.id) then out[#out + 1] = g.id end
	end
	return out
end

-- Which of the groups gids (ids, any order) a click on the map chooses
-- (spec 11.9): the one after the current group in the list's order (after
-- the last the first) when the current group is among them, else the
-- first of them; nil when gids has no group of the plan. A stop of two
-- groups and lines as near as each other go round them so.
function plan.cycleGroup(state, gids)
	local set = {}
	for _, gid in ipairs(type(gids) == "table" and gids or {}) do set[gid] = true end
	local list = {}
	for _, g in ipairs(state.groups or {}) do
		if set[g.id] then list[#list + 1] = g.id end
	end
	if #list == 0 then return nil end
	for i, gid in ipairs(list) do
		if gid == state.current then return list[i % #list + 1] end
	end
	return list[1]
end

-- Not a change of the plan (no Undo step), like the mock.
function plan.setCurrent(state, gid)
	if not plan.group(state, gid) or state.current == gid then return false end
	state.current = gid
	plan.pruneEmpty(state)
	return true
end

function plan.setKind(state, gid, kind)
	local g = plan.group(state, gid)
	if not g or not plan.KINDS[kind] or g.kind == kind then return false end
	g.kind = kind
	-- the player's kind from now on (spec 11.64 3 (a))
	g.kindAuto, g.kindFirst = nil, nil
	plan.noteKind(state, g, true)
	return true
end

-- Gives group gid the colour rgb ({r, g, b}, 0..1): gameColor (what the
-- swatch and the map draw), color the palette's nearest (index, the
-- classes of the marks), and origin's colour when ingame is true (the
-- colour went to the group's lines in the game, so what the game has is
-- that colour). No part of the signature: the status stays as it was.
-- Returns whether the group is there.
function plan.setColor(state, gid, rgb, index, ingame)
	local g = plan.group(state, gid)
	if not g or type(rgb) ~= "table" then return false end
	g.gameColor = { rgb[1], rgb[2], rgb[3] }
	if index ~= nil then g.color = index end
	if ingame and type(g.origin) == "table" then g.origin.color = { rgb[1], rgb[2], rgb[3] } end
	return true
end

-- Gives group gid the player's name (nil: its number's again). No part of
-- the signature, as its colour: the status stays as it was. Returns
-- whether the group is there.
function plan.setGroupName(state, gid, name)
	local g = plan.group(state, gid)
	if not g then return false end
	g.customName = name
	return true
end

-- The group's "does not stop at the hub" toggle (a toggle on the group's
-- card). On: the lines start at
-- the group's first stop and leave the hub out; a group with its own first
-- stop (start, read from the game) puts that stop first in its order, so the
-- line still starts there. Off: the lines start at the plan's hub again. A
-- group with the automatic order keeps it (worked out round the hub as
-- before; the lines start at its first stop). Returns whether it changed.
function plan.setNoHub(state, gid, on)
	local g = plan.group(state, gid)
	if not g or (g.noHub == true) == (on == true) then return false end
	if on then
		if type(g.start) == "table" then
			local s = g.start.stop ~= nil and plan.stop(state, g.start.stop) or nil
			if s and type(g.order) == "table" then
				local ids = { s.id }
				for _, id in ipairs(g.order) do
					if id ~= s.id then ids[#ids + 1] = id end
				end
				g.order = ids
				if not plan.inGroup(s, g.id) then
					if s.group == nil then s.group = g.id else
						s.alsoIn = s.alsoIn or {}
						s.alsoIn[g.id] = true
					end
				end
			end
			g.start = nil
		end
		g.noHub = true
	else
		g.noHub = nil
	end
	plan.tidyOrders(state)
	return true
end

-- Bus or tram (chosen per group, bus by default).
plan.MODES = { bus = true, tram = true }

function plan.mode(g)
	return (type(g) == "table" and g.mode == "tram") and "tram" or "bus"
end

function plan.setMode(state, gid, mode)
	local g = plan.group(state, gid)
	if not g or not plan.MODES[mode] or plan.mode(g) == mode then return false end
	-- no bus stops at a tram-only stop of its (spec 11.75)
	if mode == "bus" and plan.hasTramOnly(state, g) then return false end
	g.mode = mode ~= "bus" and mode or nil
	return true
end

------------------------------------------------------------------------
-- the route (spec 3.9, 4.4, 5.6, 11.36; weights.lua)
------------------------------------------------------------------------

-- The value a new group starts with (spec 3.9): the last one the player
-- chose, which the window gives the plan for one change only as
-- state.routeLast (as state.firstMode: so neither the save nor the Undo
-- history has it); none chosen yet, Vanilla with each level 中. Never a
-- track level (spec 3.9, 11.44: a new tram group's street-without-track
-- row starts at 無視 whatever another group has).
function plan.newRoute(state)
	local r = weights.copy(type(state) == "table" and state.routeLast or nil)
	r.track = nil
	return r
end

-- The group's own route (weights.copy: a full value, the default's parts
-- where it has none), kept on a tram group too.
function plan.route(g)
	return weights.copy(type(g) == "table" and g.route or nil)
end

-- Whether a group's lines in the game are tram lines: it has lines (built)
-- and they were read or built as a tram group's (the signature's mode).
-- A tram group with none (new), or with a bus group's lines it was made a
-- tram from, has nothing the game's TRAM search could run on (spec 3.9 1,
-- 11.51).
function plan.tramLines(g)
	return type(g) == "table" and type(g.built) == "string" and g.built:sub(1, 5) == "tram:"
end

-- A tram group's "標準｜カスタム" as its lines are made by (spec 3.9, 11.51):
-- its own tramMode while its lines are tram lines (plan.tramLines), else
-- カスタム (a new tram line needs BHP's own way to lay its track; the
-- group's tramMode is kept, so it comes back with its lines). Nil, junk:
-- カスタム.
function plan.tramMode(g)
	if plan.tramLines(g) and g.tramMode == weights.VANILLA then return weights.VANILLA end
	return weights.BHP
end

-- The route the group's lines are made by: a tram group's mode is its own
-- (plan.tramMode, spec 3.9, 11.51; カスタム = BHP's own way),
-- with its track level; a bus group's has no track level. The group's own
-- value (route.mode, the bus switch) is not touched, so a bus group made a
-- tram and back has its switch as it was.
function plan.routeUsed(g)
	local r = plan.route(g)
	if plan.mode(g) == "tram" then
		r.mode, r.track = plan.tramMode(g), weights.trackLevel(r)
	else
		r.track = nil
	end
	return r
end

-- The text of plan.routeUsed: a bus group's four fields, a tram group's
-- five (weights.encodeFull).
function plan.routeKey(g)
	return weights.encodeFull(plan.routeUsed(g))
end

-- Whether the group's route is the one of text base (plan.routeKey's; nil:
-- none kept, the default): for a bus group the mode and its three levels;
-- where either is a tram group's, the four levels, and where both are, the
-- mode too (a tram group's 標準｜カスタム, spec 4.4, 11.51); that the group
-- was made a tram or a bus is its mode's change, not its route's.
function plan.sameRoute(g, base)
	local b = weights.decode(base)
	local tram = plan.mode(g) == "tram"
	if tram or (b ~= nil and b.track ~= nil) then
		if not weights.equalTram(type(g) == "table" and g.route or nil, b) then return false end
		if tram and b ~= nil and b.track ~= nil then return plan.tramMode(g) == b.mode end
		return true
	end
	return plan.routeKey(g) == (base or weights.encode(nil))
end

-- Whether a group with lines has a route set apart from the one it was
-- opened or built with (g.routeBase; none = Vanilla). Outside the
-- signature, as the removed waypoints (spec 4.4): the signature is what
-- the lines' stops and order are, and the same way chosen otherwise is a
-- change still (the user picks a route to build; it is built with the
-- waypoints of that route, 4.5).
function plan.routeChanged(g)
	if type(g) ~= "table" or not g.built then return false end
	return not plan.sameRoute(g, g.routeBase)
end

-- Whether the group's lines were made by BHP's route (g.routeBase: the
-- value read at the open, or the last build's; or by BHP's own tram way,
-- g.routeMark, and the group is a bus group since) and it is Vanilla now:
-- its next build takes every waypoint off its lines (spec 4.5 8, 11.36,
-- 11.44). A group read at the open as Vanilla never is, whatever it was
-- switched to and back since. A tram group on 標準 is by its mark alone
-- (its lines built カスタム, at the open or the last build; spec 4.5 8,
-- 11.51): a four-field bhp row, a bus line given trams, is not.
function plan.routeBackToVanilla(g)
	if type(g) ~= "table" or not g.built then return false end
	if plan.routeUsed(g).mode == weights.BHP then return false end
	if g.routeMark then return true end
	if plan.mode(g) == "tram" then return false end
	local base = weights.decode(g.routeBase)
	return base ~= nil and base.mode == weights.BHP and base.track == nil
end

-- The group's lines are made by its route now (the open, a build).
function plan.markRouteBuilt(g)
	if type(g) == "table" then g.routeBase = plan.routeKey(g) end
end

-- Sets parts of a group's route (weights.apply: { mode = "bhp" },
-- { turn = 3 }, ...). A bus group has no track row (spec 3.9, 11.44): a
-- change naming it is refused whole. A tram group's mode is its tramMode
-- (spec 3.9, 11.51), not route.mode; 標準 only while its lines are tram
-- lines (plan.tramLines; the game's search too, model.setRoute). False for
-- no group, a change that is none or not valid, or the value it has
-- already. Returns whether it changed.
function plan.setRoute(state, gid, change)
	local g = plan.group(state, gid)
	if not g or type(change) ~= "table" then return false end
	local tram = plan.mode(g) == "tram"
	if not tram and change.track ~= nil then return false end
	local rest, tramMode = change, nil
	if tram and change.mode ~= nil then
		if not weights.MODES[change.mode] then return false end
		if change.mode == weights.VANILLA and not plan.tramLines(g) then return false end
		tramMode = change.mode
		rest = {}
		for k, v in pairs(change) do if k ~= "mode" then rest[k] = v end end
	end
	local r = g.route
	if next(rest) ~= nil then
		r = weights.apply(g.route, rest)
		if not r then return false end
	end
	local sameLevels = tram and weights.equalTram(r, g.route) or not tram and weights.equal(r, g.route)
	if sameLevels and (tramMode == nil or tramMode == plan.tramMode(g)) then return false end
	g.route = r
	if tramMode then g.tramMode = tramMode end
	return true
end

function plan.setVehicles(state, gid, n, minimum)
	local g = plan.group(state, gid)
	if not g or type(n) ~= "number" then return false end
	n = math.max(minimum or 0, math.floor(n))
	if n == g.veh then return false end
	g.veh = n
	return true
end

-- Moves a stop one place earlier (delta -1) or later (delta 1) on the
-- group's line. current: the group's stop ids in the order shown now (the
-- automatic one, or the hand order): the first move turns it into the hand
-- order. The hub, at both ends, is not in the list and does not move.
-- The places of excluded stops in the hand order (plan.keepsPlace) stay
-- where they are: the shown stops take the shown stops' places in their
-- new order, so a stop put back later is still between the stops it was
-- between, unless the two of them were the ones swapped (spec 11.13, 7 D).
function plan.moveStop(state, gid, current, stopId, delta)
	local g = plan.group(state, gid)
	if not g or (delta ~= 1 and delta ~= -1) or type(current) ~= "table" then return false end
	local inGroup = {}
	for _, s in ipairs(plan.groupStops(state, gid)) do inGroup[s.id] = true end
	local ids, at = {}, nil
	for _, id in ipairs(current) do
		if inGroup[id] then
			ids[#ids + 1] = id
			if id == stopId then at = #ids end
		end
	end
	if not at then return false end
	local to = at + delta
	if to < 1 or to > #ids then return false end
	ids[at], ids[to] = ids[to], ids[at]
	if type(g.order) == "table" then
		local shown = {}
		for _, id in ipairs(ids) do shown[id] = true end
		local out, k, seen = {}, 1, {}
		for _, id in ipairs(g.order) do
			if not seen[id] then
				seen[id] = true
				if shown[id] then
					out[#out + 1] = ids[k]
					k = k + 1
				else
					out[#out + 1] = id
				end
			end
		end
		for i = k, #ids do out[#out + 1] = ids[i] end
		ids = out
	end
	g.order = ids
	-- the player's own order from now on
	g.put, g.loopOrder = nil, nil
	plan.tidyOrders(state)
	return true
end

-- A stop dragged onto another stop's row of the group's list (spec 3.6,
-- 11.23): it takes that row's place, before it going up and after it going
-- down, and the stops between shift by one. current: as moveStop's. Done
-- as that many moves of one (moveStop), so the result is the same as
-- pressing ↑ or ↓ |j - k| times, the places of excluded stops and stops
-- still to place included (11.13 (10), (12)): written once here, the two
-- could part. Returns whether the order changed; a drop onto itself, onto a
-- stop not in current or of another group changes nothing.
function plan.dropStop(state, gid, current, stopId, ontoId)
	local g = plan.group(state, gid)
	if not g or type(current) ~= "table" or stopId == ontoId then return false end
	local inGroup = {}
	for _, s in ipairs(plan.groupStops(state, gid)) do inGroup[s.id] = true end
	local ids, at, to = {}, nil, nil
	for _, id in ipairs(current) do
		if inGroup[id] then
			ids[#ids + 1] = id
			if id == stopId then at = #ids end
			if id == ontoId then to = #ids end
		end
	end
	if not at or not to then return false end
	local delta = to > at and 1 or -1
	local moved = false
	while at ~= to do
		if not plan.moveStop(state, gid, ids, stopId, delta) then break end
		-- the list as shown after the move, for the next one
		ids[at], ids[at + delta] = ids[at + delta], ids[at]
		at = at + delta
		moved = true
	end
	return moved
end

-- Back to the automatic order.
function plan.autoOrder(state, gid)
	local g = plan.group(state, gid)
	if not g or g.order == nil then return false end
	g.order, g.put, g.loopOrder = nil, nil, nil
	return true
end

-- The places the player took out of the plan: the new stops excluded
-- before they were placed, { {x, y} }. The placement options keep away from
-- them (coverage.options' avoid); they are kept with the plan (an excluded
-- stop stays in it, and in the save), so the options avoid them after
-- loading too. And the places of the stops the player deleted
-- (state.erased, saved too).
function plan.avoidPlaces(state)
	local out = {}
	for _, s in ipairs(state.stops or {}) do
		if s.excluded and not s.existing and not plan.comes(s) and not s.phys then out[#out + 1] = { x = s.x, y = s.y } end
	end
	for _, p in ipairs(type(state.erased) == "table" and state.erased or {}) do out[#out + 1] = { x = p.x, y = p.y } end
	return out
end

-- The stops in the game the player took out of the plan by hand, { {x, y} }
-- (BHP-56: excluding keeps a stop out of the coverage
-- and off the lines tab). The options count them as not there (model's
-- optionBase), so without this the run would put a new stop right beside
-- one, on the street the player just took out. Not a stop the planner took
-- out for its cargo (cargoOut): trucks stop there, no bus, and a bus stop
-- beside it is a fair place to reach its buildings. A stop the player put
-- back is not excluded, so it is off the list again.
function plan.excludedPlaces(state)
	local out = {}
	for _, s in ipairs(state.stops or {}) do
		if s.excluded and not s.cargoOut and (s.existing or s.phys) and type(s.x) == "number" and type(s.y) == "number" then
			out[#out + 1] = { x = s.x, y = s.y }
		end
	end
	return out
end

-- a new stop of an option this close to one in the plan is that stop
-- (metres; the options are street midpoints, the same street gives the
-- same point)
plan.SAME_PLACE = 1

-- A different placement option, or the same one again after stops were
-- taken out (the option then places the stops that replace them). What the
-- player did with the stops stays:
--   the town's stops (existing) and the stops already in the game (phys)
--   keep their group and their excluded mark: they are there in every
--   option;
--   a stop to place the player added or moved by hand (hand) stays;
--   an excluded new stop stays, excluded: it marks a place the options
--   avoid (plan.avoidPlaces) and can be put back;
--   a new stop of the option at the place of one in the plan is that stop,
--   with its id, name and group (the options are prefixes of one greedy
--   run, so a bigger option keeps the smaller one's stops);
--   the option's other new stops, and the town's stops the plan does not
--   have, join the first group while the town has no lines, else no group
--   (plan.newStopGroup): built lines stay as they are, the player puts the
--   new stops into groups on the map.
-- The groups stay (pruneEmpty drops the ones left empty). The hub stays,
-- unless it was a new stop that is gone. Lines in the game do not stop
-- it: their stops are in the game, so every option keeps them.
--   placed: the option's new stops, { {x, y, name, cap, edge} }
--   existing: the town's stops, { {id, x, y, name, entity, cap} }
--   nameFor(k): the name of the new stop "n<k>" (nil: placed's name)
--   hasLines: the town has lines (plan.newStopGroup)
function plan.changeOption(state, option, placed, existing, nameFor, hasLines)
	local kept, loose, used, gone = {}, {}, {}, state.goneIds or {}
	for _, s in ipairs(state.stops) do
		used[s.id] = true
		if s.existing or s.phys or s.excluded or s.hand then kept[#kept + 1] = s else loose[#loose + 1] = s end
	end
	local function near(a, p)
		local dx, dy = a.x - p.x, a.y - p.y
		return dx * dx + dy * dy <= plan.SAME_PLACE * plan.SAME_PLACE
	end
	local taken = {}
	local stops, fresh = {}, {}
	for _, p in ipairs(placed or {}) do
		local match, clash = nil, false
		for _, s in ipairs(loose) do
			if not taken[s] and near(s, p) then
				match = s
				break
			end
		end
		for _, s in ipairs(kept) do
			if near(s, p) then clash = true end
		end
		if match then
			taken[match] = true
			match.cap = p.cap or match.cap
			if p.cap then match.visit = p.visit end
			match.edge = p.edge or match.edge
			stops[#stops + 1] = match
		elseif not clash then
			stops[#stops + 1] = p
			fresh[p] = true
		end
	end
	local dropped, hubGone = 0, false
	local hub = state.hub
	for _, s in ipairs(loose) do
		if not taken[s] then
			dropped = dropped + 1
			used[s.id] = nil
			if hub and hub.kind == "stop" and hub.id == s.id then hubGone = true end
		end
	end
	-- a stop this mod placed keeps its plan id (n<k>) while the town lists
	-- it as g<entity>: matched by entity too, or each option press after a
	-- reopen added it a second time (BHP-36)
	local haveEntity = {}
	for _, s in ipairs(state.stops) do
		if s.entity ~= nil then haveEntity[s.entity] = true end
		if s.from then haveEntity[s.from.entity] = true end
	end
	local missing = {}
	for _, e in ipairs(existing or {}) do
		if not plan.stop(state, e.id) and not (e.entity ~= nil and haveEntity[e.entity]) then
			missing[#missing + 1] = e
		end
	end
	if option == state.option and next(fresh) == nil and dropped == 0 and #missing == 0 then return false end

	-- a dropped stop's id may go to a new stop: it leaves the hand orders
	-- first, so the new stop does not take its place in one
	for _, g in ipairs(state.groups) do
		if type(g.order) == "table" then
			local ids = {}
			for _, id in ipairs(g.order) do
				if used[id] then ids[#ids + 1] = id end
			end
			g.order = #ids > 0 and ids or nil
		end
		dropFromLoopOrder(g, function(id) return used[id] end)
	end
	local group = plan.newStopGroup(state, hasLines)
	local function freeNumber()
		local k = 1
		while used["n" .. k] or gone["n" .. k] do k = k + 1 end
		used["n" .. k] = true
		return k
	end
	for i, p in ipairs(stops) do
		if fresh[p] then
			local k = freeNumber()
			local id = "n" .. k
			stops[i] = { id = id, x = p.x, y = p.y, name = (nameFor and nameFor(k)) or p.name or id,
				group = group, excluded = false, phys = false, existing = false, cap = p.cap or 0, visit = p.visit, edge = p.edge }
			state.nextStop = math.max(state.nextStop or 1, k + 1)
		end
	end
	for _, s in ipairs(kept) do stops[#stops + 1] = s end
	for _, e in ipairs(missing) do
		stops[#stops + 1] = { id = e.id, x = e.x, y = e.y, name = e.name or e.id, group = group, excluded = false,
			phys = true, existing = true, entity = e.entity, cap = e.cap or 0, visit = e.visit, terminal = e.terminal, mx = e.mx, my = e.my,
			cx = e.cx, cy = e.cy, areas = e.areas, boxes = e.boxes, tramOnly = e.tramOnly }
		plan.settleTramOnly(state, stops[#stops])
	end
	state.stops = stops
	state.option = option
	-- checked before the ids are handed out again: a new stop may get the
	-- id of the hub stop that went
	if hubGone or (hub and hub.kind == "stop" and not plan.stop(state, hub.id)) then state.hub = nil end
	plan.pruneEmpty(state)
	return true
end

-- After the build: the groups made or rebuilt now match the game.
--   results: { [gid] = { lines = {...}, stops = { [stop id] = station group } } }
function plan.markBuilt(state, results)
	for gid, r in pairs(results or {}) do
		local g = plan.group(state, gid)
		if g then
			g.built = plan.signature(state, g)
			plan.markKind(state, g)
			plan.markRouteBuilt(g)
			g.lines = r.lines or g.lines
		end
	end
	return true
end

------------------------------------------------------------------------
-- Undo / Redo
------------------------------------------------------------------------

function plan.history()
	return { undo = {}, redo = {} }
end

-- Runs fn(state) and, when it changed something, keeps the state before it.
-- Each change is a step of its own: the first click of a double click only
-- chooses a group (no step, spec 11.9), so there is nothing to merge with
-- the double click any more. Returns whether something changed.
function plan.commit(history, state, label, fn)
	local before = plan.clone(state)
	local changed = fn(state)
	if not changed then return false end
	history.undo[#history.undo + 1] = { before = before, label = label }
	if #history.undo > plan.MAX_UNDO then table.remove(history.undo, 1) end
	history.redo = {}
	return true
end

local function replace(state, with)
	-- the switch between buses and trams a group is in the middle of (g.switch,
	-- spec 11.87) is where its lines in the game are, not a part of the plan:
	-- the group keeps it over an Undo and a Redo
	local marks = {}
	for _, g in ipairs(state.groups or {}) do marks[g.id] = { switch = g.switch } end
	for k in pairs(state) do state[k] = nil end
	for k, v in pairs(with) do state[k] = v end
	for _, g in ipairs(state.groups or {}) do
		if marks[g.id] then g.switch = plan.clone(marks[g.id].switch) end
	end
end

-- Undo/Redo change the state table in place (the window keeps a reference
-- to it). They return the label of the step, or nil when there is none.
function plan.undo(history, state)
	local op = table.remove(history.undo)
	if not op then return nil end
	history.redo[#history.redo + 1] = { after = plan.clone(state), label = op.label }
	replace(state, op.before)
	return op.label
end

function plan.redo(history, state)
	local op = table.remove(history.redo)
	if not op then return nil end
	history.undo[#history.undo + 1] = { before = plan.clone(state), label = op.label }
	replace(state, op.after)
	return op.label
end

-- The lines are in the game now: nothing before this can be undone.
function plan.clearHistory(history)
	history.undo = {}
	history.redo = {}
end

function plan.canUndo(history) return #history.undo > 0 end
function plan.canRedo(history) return #history.redo > 0 end
function plan.undoLabel(history)
	local op = history.undo[#history.undo]
	return op and op.label or nil
end
function plan.redoLabel(history)
	local op = history.redo[#history.redo]
	return op and op.label or nil
end

return plan
