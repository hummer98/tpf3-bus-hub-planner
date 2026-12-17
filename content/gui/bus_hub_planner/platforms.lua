-- Bus Hub Planner: the platform each stop of a line takes, picked over the
-- whole round (spec 5.8, 11.49; the plan bhp_platform_choice_plan_20261213).
-- The user (2026-12-13): on a line A->B->C->A the shortest way for A->B can
-- end at a platform that makes B->C, and so the whole line, longer; so the
-- platforms go into the search, to be judged in the game. Picking leg by leg
-- (the leg in arrives at the cheaper platform, the leg out leaves from there)
-- can make the next leg long; this picks one platform a stop so that the
-- round's sum of the legs' costs is the least.
-- Pure Lua: the callers (model.searchBhp, model.searchLine) search the legs
-- and give the costs as tables.

local platforms = {}

-- How a line's platforms are picked (spec 5.8; 11.49 §6): "round" (the
-- whole round's least sum, new) or "greedy" (leg by leg, as the commit
-- before 11.49). A value of this Lua state only (no save): a load of the
-- game is "round" again. The e2e's platformchoice sets it, state's
-- platformChoice reads it. Not on the screen (the plan's §6).
platforms.DEFAULT = "round"
local choice = platforms.DEFAULT

function platforms.choice() return choice end

-- Sets the choice; returns whether it changed. Anything but "round" or
-- "greedy" changes nothing.
function platforms.setChoice(v)
	if v ~= "round" and v ~= "greedy" then return false end
	if v == choice then return false end
	choice = v
	return true
end

-- [仮] the caps (spec 5.8): a stop with more platforms than CAND_MAX is cut
-- to the leg-by-leg pick's one (capped); a line whose searches would be more
-- than SEARCH_MAX keeps the leg-by-leg picks (why "tooMany").
platforms.CAND_MAX = 8
platforms.SEARCH_MAX = 256

local function isList(t) return type(t) == "table" end

-- The searches the costs of cands take: how "starts" (one walk from each
-- platform to every platform of the next stop: model.searchBhp's
-- lanes.searchAll, sum of |P_i|), "pairs" (one search a pair: the game's
-- findPathNodeToNode gives one answer for many ends, sum of |P_i||P_i+1|).
function platforms.searchCount(cands, n, how)
	local s = 0
	for i = 1, n do
		local a = isList(cands[i]) and #cands[i] or 0
		if how == "pairs" then
			local b = isList(cands[i % n + 1]) and #cands[i % n + 1] or 0
			s = s + a * b
		else
			s = s + a
		end
	end
	return s
end

-- The candidates of a line's n stops, cut and counted (in this order, the
-- plan's §3.3): cands[i] = the platforms (keys: anything but nil; a key
-- twice kept once) of stop i; greedy[i] = the leg-by-leg pick's (nil: none).
-- 1. a stop with more than CAND_MAX is cut to greedy's one (or, without it
--    among them, to its first CAND_MAX), capped counts such stops;
-- 2. searches = platforms.searchCount (how);
-- 3. why: "short" (fewer than 2 stops), "noNode" (a stop with no platform),
--    "single" (every stop one platform: nothing to pick), "tooMany"
--    (searches > SEARCH_MAX); nil: the round is to be searched.
-- Returns { n, cands, capped, searches, why }.
function platforms.prepare(cands, greedy, n, how)
	cands = isList(cands) and cands or {}
	greedy = isList(greedy) and greedy or {}
	n = type(n) == "number" and n or 0
	local out = { n = n, cands = {}, capped = 0, searches = 0 }
	if n < 2 then
		out.why = "short"
		return out
	end
	local many = false
	for i = 1, n do
		local list, seen = {}, {}
		for _, k in ipairs(isList(cands[i]) and cands[i] or {}) do
			if k ~= nil and not seen[k] then
				seen[k] = true
				list[#list + 1] = k
			end
		end
		if #list > platforms.CAND_MAX then
			out.capped = out.capped + 1
			local g = greedy[i]
			if g ~= nil and seen[g] then
				list = { g }
			else
				local cut = {}
				for j = 1, platforms.CAND_MAX do cut[j] = list[j] end
				list = cut
			end
		end
		if #list == 0 then out.why = "noNode" end
		if #list > 1 then many = true end
		out.cands[i] = list
	end
	if out.why then return out end
	if not many then
		out.why = "single"
		return out
	end
	out.searches = platforms.searchCount(out.cands, n, how)
	if out.searches > platforms.SEARCH_MAX then out.why = "tooMany" end
	return out
end

local INF = math.huge
-- a < b by more than a rounding error (b may be INF: anything finite is less)
local function less(a, b)
	if b == INF then return a < INF end
	return a < b - 1e-9 * (1 + math.abs(b))
end

-- The cost of leg i from candidate a to b in t (t[i][a][b], a number; nil
-- or junk: no way), 0 on a dead leg.
local function cell(t, dead, i, a, b)
	if dead[i] then return 0 end
	local row = isList(t[i]) and t[i][a]
	local v = isList(row) and row[b] or nil
	if type(v) ~= "number" or v ~= v or v < 0 then return INF end
	return v
end

-- The sum of t over the picks at (at[i]: an index into stop i's
-- candidates) round the ring; nil when a pick is missing or a leg has no
-- way there.
function platforms.sum(t, at, n, dead)
	if not isList(t) or not isList(at) then return nil end
	dead = isList(dead) and dead or {}
	local s = 0
	for i = 1, n do
		local a, b = at[i], at[i % n + 1]
		if dead[i] then
			-- (counts 0)
		elseif a == nil or b == nil then
			return nil
		else
			local v = cell(t, dead, i, a, b)
			if v == INF then return nil end
			s = s + v
		end
	end
	return s
end

-- The platforms that make the round's sum least (the plan's §3.2): prep =
-- platforms.prepare's (why nil), t[i][a][b] = the cost of leg i from
-- candidate a of stop i to candidate b of the next stop (the last leg back
-- to stop 1; indices into prep.cands; nil: no way), greedy[i] = the
-- leg-by-leg pick (keys).
-- A leg with no way for any pair (dead) counts 0 for every pair: the
-- others decide. One stop's platform is both where its leg in arrives and
-- where its leg out leaves, so "leave where you arrived" (spec 4.5 5b)
-- holds without a search again.
-- Solved by fixing stop 1's platform, one by one, and carrying the least
-- sum so far stop by stop (dynamic programming), the last leg back to the
-- fixed one. A tie keeps greedy's picks, then the platforms first in the
-- candidates' order.
-- Returns { pick = { [i] = key }, at = { [i] = index }, round (the sum),
-- greedy (greedy's sum in t; nil: a pick of greedy's not among the
-- candidates or a leg of it with no way), changed (stops whose pick is
-- not greedy's), dead = { leg i }, why ("noRound": no combination has a
-- way on every leg that has any: greedy's picks kept) }.
function platforms.solve(prep, t, greedy)
	prep = isList(prep) and prep or {}
	t = isList(t) and t or {}
	greedy = isList(greedy) and greedy or {}
	local n = type(prep.n) == "number" and prep.n or 0
	local C = isList(prep.cands) and prep.cands or {}
	local out = { pick = {}, at = {}, changed = 0, dead = {} }
	local gAt = {}
	for i = 1, n do
		for j, k in ipairs(isList(C[i]) and C[i] or {}) do
			if greedy[i] ~= nil and k == greedy[i] then gAt[i] = j end
		end
	end
	local dead = {}
	for i = 1, n do
		local any = false
		local A = isList(C[i]) and C[i] or {}
		local B = isList(C[i % n + 1]) and C[i % n + 1] or {}
		for a = 1, #A do
			for b = 1, #B do
				if cell(t, {}, i, a, b) < INF then any = true end
			end
		end
		if not any then
			dead[i] = true
			out.dead[#out.dead + 1] = i
		end
	end
	local function keepGreedy(why)
		out.why = why
		for i = 1, n do out.pick[i], out.at[i] = greedy[i], gAt[i] end
		out.round = platforms.sum(t, gAt, n, dead)
		out.greedy = out.round
		return out
	end
	if n < 2 then return keepGreedy("short") end
	for i = 1, n do
		if not isList(C[i]) or #C[i] == 0 then return keepGreedy("noNode") end
	end
	local best, bestAt = INF, nil
	for s = 1, #C[1] do
		-- dist[j]: the least sum from stop 1 on s to stop i on j; via: the
		-- one before
		local dist, via = { [s] = 0 }, {}
		for i = 1, n - 1 do
			local nd, nv = {}, {}
			for b = 1, #C[i + 1] do
				for a = 1, #C[i] do
					local d = dist[a]
					if d ~= nil and d < INF then
						local w = cell(t, dead, i, a, b)
						if w < INF and (nd[b] == nil or less(d + w, nd[b])) then nd[b], nv[b] = d + w, a end
					end
				end
			end
			dist, via[i + 1] = nd, nv
		end
		for a = 1, #C[n] do
			local d = dist[a]
			if d ~= nil then
				local w = cell(t, dead, n, a, s)
				if w < INF and less(d + w, best) then
					best = d + w
					local at = { [1] = s, [n] = a }
					for i = n, 3, -1 do at[i - 1] = via[i][at[i]] end
					bestAt = at
				end
			end
		end
	end
	if bestAt == nil then return keepGreedy("noRound") end
	local g = platforms.sum(t, gAt, n, dead)
	out.greedy = g
	if g ~= nil and not less(best, g) then
		-- (a tie: greedy's, so a line with nothing to gain keeps its platforms)
		bestAt, best = gAt, g
	end
	out.round = best
	for i = 1, n do
		out.at[i] = bestAt[i]
		out.pick[i] = C[i][bestAt[i]]
		if out.pick[i] ~= greedy[i] then out.changed = out.changed + 1 end
	end
	return out
end

-- The record's numbers rounded to 0.1 (route.search's and ways.platforms'
-- platforms entry, spec 5.8, 8.1): nil stays nil.
function platforms.r1(v)
	if type(v) ~= "number" or v ~= v or v == INF then return nil end
	return math.floor(v * 10 + 0.5) / 10
end

return platforms
