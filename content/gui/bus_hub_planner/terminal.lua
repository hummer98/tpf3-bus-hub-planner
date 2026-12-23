-- Bus Hub Planner: a built group's stop row opens base's "Select Terminals"
-- (the line manager's TerminalSelection, gui/line_vehicle_mgmt/
-- line_manager_panel.tl:129) for that stop of the group's game line (spec
-- 3.6, 11.47 stage 2).
-- Select Terminals is for existing lines only, not for
-- new ones; a terminal changed is a change of the line as it is, so BHP only
-- reads it again. So a row of a group with lines (built or changed) whose
-- stop the game line stops at now gets the button; a change made there is the
-- game line's own, which the planner reads again (refreshLive, spec 11.47
-- stage 1): the plan is not touched.
--
-- Made from the spike of step 0 (branch terminal-spike 817e440,
-- T1-T4, T6 pass on 40460): base's own
-- TerminalSelection drawn in base's PopoverWindow, the change sent as
-- BHP's rotate sends a line (build.setStopPlatform).
--
-- TerminalSelection is a local of base's line_manager_panel.tl; the file
-- hands out only LineManagerPanel. Its six recipes are registered in one
-- order in 40444, 40456, 40459 and 40460 (SelectTerminalButton,
-- TerminalSelection, LineDragHandle, LineStopItem, LineStopItemPreview,
-- LineManagerPanel [ソース]), and TerminalSelection was LineManagerPanel's
-- id - 4 on 40460 [計測 T1: present 6 of 6, the popover drew "停留所1のタ
-- ーミナル"]. No file is required here: LineManagerPanel is taken from
-- package.loaded only (base loads it before the line manager opens, on
-- 40444 too [計測 S13]), so no recipe is registered again.
--
-- A wrong id draws another recipe with these params, and a recipe's
-- failure while drawn is not caught by a pcall (the TF3 GUI modding notes,
-- 2026-11-27): so the button is there only on the builds in
-- terminal.BUILDS, and on any other it is not drawn and one warn line says
-- so. 40460: its e2e passed (spike T1-T4, T6). 40444 (stable): the same six
-- recipes in the same order [ソース], and its e2e in a copy of the stable
-- game passed (the plan's stage 4, S1, 2026-12-13)
-- [計測]. 40461 (preview, 2026-12-15) went in on its source
-- alone: its line_manager_panel.tl and manager_window.tl are the same
-- bytes as 40460's [ソース: cmp of the two base snapshots], so the six
-- recipes and their order are 40460's; its e2e passed
--. 40462 (preview, 2026-12-15) is in on its
-- source alone too (BHP-114: left out, the button was not drawn on 40462):
-- its line_manager_panel.tl is the same bytes as 40460's and 40461's, and
-- react.lua, popover_react_util.tl, line_util.tl, line_react_util.tl and
-- game_react_globals.tl are 40461's; manager_window.tl differs in one line
-- only (8763, toolStack.push's allowStacking), not the iconPaths
-- [ソース: cmp of the base snapshots 40461 and 40462]; its e2e passed
--. 40464 (2026-12-16) is in on its source alone
-- too (BHP-118): the text files of its gui/ that the base snapshots hold are
-- the same bytes as 40462's [ソース: diff of the two base snapshots]; its
-- e2e passed.
--
-- Why a list of builds and not a check at run time (BHP-114): base hands
-- out only LineManagerPanel from the file, so there is no second exported
-- recipe to check the ids' layout against (as Enhanced Vehicle Store checks
-- its window's id against the entry point's), and a recipe's name cannot be
-- read from its id (react.GetRecipeName takes the exported function; the
-- local ones are reached by id only, and debug.getupvalue is nil in the
-- GUI's Lua [計測]). Six functions at the six ids are
-- there whatever the file registers, so they do not tell a changed file.
-- So each new build is added by hand once its line_manager_panel.tl is
-- compared (docs/e2e.md, "本体の更新のたびに直す行").
local terminal = {}

-- the builds the button is drawn on (spec 11.47 stage 2, the plan §6; a new
-- build added once its source matches a listed build's or its e2e passes)
terminal.BUILDS = { 40444, 40460, 40461, 40462, 40464 }
-- LineManagerPanel's id + these: the six recipes of line_manager_panel.tl
terminal.OFFSETS = { -5, -4, -3, -2, -1, 0 }
terminal.TERMINAL_OFFSET = -4
terminal.PANEL_FILE = "line_vehicle_mgmt/line_manager_panel.tl"
-- each popover gets a new key (base's own popovers do so too, so a new
-- one does not take an old one's place); closed by its own key only, so
-- other mods' and base's popovers stay
terminal.KEY_PREFIX = "hummer_bus_hub_planner.terminal."
terminal.WINDOW_CLASS = "select-terminal, management"
terminal.MENU_CLASS = "bhp-term-menu"
-- the three pictures TerminalSelection draws (base's iconPaths,
-- manager_window.tl 6501-6536 in 40460, the same in 40444 [ソース])
terminal.ICONS = {
	alternativeTerminal = "::/gui/line_vehicle_mgmt/icons/terminal_alternative_20.tga",
	problemArrow = "::/gui/line_vehicle_mgmt/icons/special_arrow_down.tga",
	problemAlert = "::/gui/statistics/icons/alert.tga",
}
-- where a popover opens when the button's place cannot be read (a share
-- of the screen)
terminal.X, terminal.Y = 0.5, 0.3
-- the changes kept for the e2e, newest last
terminal.SENT_KEPT = 10
-- s a line read for the popover is kept when its revision cannot be read
terminal.LINE_KEEP = 1
-- s after base closed this module's popover or menu on a press outside it
-- in which a press of the same row's button only closes it: the press on
-- the button is that press outside (base's PopoverWindowContent closes on
-- the mouse's Pressed, a Button's onClick comes on Released), so the
-- button works as base's TogglePopoverButton (popover_react_util.tl
-- 64-90: a press while open closes) [推測: the order of the two events]
terminal.TOGGLE_GAP = 0.5
-- the most fields of a Revision's num compared (terminal.revisionKey)
terminal.REV_FIELDS = 8

-- The game, replaceable for the unit tests. Each is called in a pcall.
terminal.env = {
	-- the build as a number (api.util.getBuildVersion, a string, in both
	-- builds' util.d.tl [ソース]; the global getBuildVersion as base's
	-- mod_util.tl reads it)
	build = function()
		local ok, v = pcall(function() return api.util.getBuildVersion() end)
		if not ok or v == nil then v = getBuildVersion() end
		return tonumber(v)
	end,
	react = function() return ug_require "::/gui/main/react.lua" end,
	loaded = function() return package.loaded end,
	reactGlobal = function()
		local ok, v = pcall(function() return _G._react end)
		if ok and v ~= nil then return v end
		return _react
	end,
	windows = function() return (ug_require "::/gui/main/game_react_globals.tl").getDefaultWindowApi() end,
	popover = function() return (ug_require "::/gui/main/popover_react_util.tl").PopoverWindow end,
	-- the line as base's line manager holds it (line_util.tl 87 in both
	-- builds [ソース]; the file registers no recipe)
	reactLine = function(line)
		return (ug_require "::/gui/line_vehicle_mgmt/line_util.tl").getReactLineFromGameState(line)
	end,
	revision = function(line) return api.engine.getRevision(line) end,
	-- the popover's title, base's own words (line_manager_panel.tl 1069)
	title = function() return _("Select Terminals") end,
	now = function() return api.util.getApplicationTime() end,
	-- the platforms of a station group: { [station 1-based] = its
	-- terminals' count }, as base's popover lists them (line_manager_panel.tl
	-- 165-172 [ソース])
	terminals = function(group)
		local out = {}
		local sg = api.engine.getComponent(group, api.type.ComponentType.STATION_GROUP)
		for i = 1, #sg.stations do
			local st = api.engine.getComponent(sg.stations[i], api.type.ComponentType.STATION)
			out[i] = st and #st.terminals or 0
		end
		return out
	end,
	send = function(line, stopIndex, change, kind, done)
		return require("hummer_bus_hub_planner::/gui/bus_hub_planner/game_build.lua").setStopPlatform(line,
			stopIndex, change, kind, done)
	end,
	log = function(key, msg, level, data)
		return require("hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua").log(key, msg, level, data)
	end,
	trace = function(kind, data)
		return require("hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua").add(kind, data)
	end,
}

local function call(name, ...)
	local fn = terminal.env[name]
	if type(fn) ~= "function" then return false, "no env." .. tostring(name) end
	return pcall(fn, ...)
end

local function log(key, msg, level, data) call("log", "terminal:" .. key, msg, level or "warn", data) end
local function record(data) call("trace", "terminal", data) end

-- what the e2e's state reads (state.termPopover); plain values only
local T
function terminal.reset()
	T = { build = nil, buildOk = nil, warned = false, id = nil, present = nil, why = nil, n = 0, opens = 0,
		stop = nil, sent = {}, lineReads = 0, loadedKey = nil, avail = nil, menu = nil, closed = nil }
	terminal.current = nil
end
terminal.reset()

-- Whether this build is one of terminal.BUILDS: ok, the build (nil when it
-- cannot be read). The first refusal is one warn line.
function terminal.checkBuild()
	local ok, b = call("build")
	b = ok and type(b) == "number" and b or nil
	T.build = b
	local known = false
	for _, x in ipairs(terminal.BUILDS) do if b == x then known = true end end
	T.buildOk = known
	if not known and not T.warned then
		T.warned = true
		log("build", "the terminal button is not drawn on build " .. tostring(b) .. " (only on "
			.. table.concat(terminal.BUILDS, ", ") .. ")", "warn", { build = b })
	end
	return known, b
end

-- The id and function of base's TerminalSelection: { id (LineManagerPanel's),
-- present (true or false for each of terminal.OFFSETS), recipe, key (the
-- package.loaded key it came from) } or nil, why ("notLoaded": the panel's
-- file not in package.loaded; "noId": react gives no id for it;
-- "noRecipe": one of the six not there) and what was found.
function terminal.findRecipe()
	local out = { present = {} }
	local okL, loaded = call("loaded")
	if not okL or type(loaded) ~= "table" then return nil, "notLoaded", out end
	local panel = nil
	pcall(function()
		for k, v in pairs(loaded) do
			if type(k) == "string" and k:sub(-#terminal.PANEL_FILE) == terminal.PANEL_FILE and type(v) == "function" then
				panel, out.key = v, k
				break
			end
		end
	end)
	if not panel then return nil, "notLoaded", out end
	local okR, react = call("react")
	local okI, id = false, nil
	if okR and type(react) == "table" then okI, id = pcall(react.GetRecipeId, panel) end
	if not okI or type(id) ~= "number" then return nil, "noId", out end
	out.id = id
	local okG, g = call("reactGlobal")
	local fns = nil
	if okG and type(g) == "table" then pcall(function() fns = g.originalRecipeFn end) end
	local all = true
	for i, d in ipairs(terminal.OFFSETS) do
		local f = nil
		if type(fns) == "table" then pcall(function() f = fns[id + d] end) end
		out.present[i] = type(f) == "function"
		if not out.present[i] then all = false end
		if d == terminal.TERMINAL_OFFSET then out.recipe = f end
	end
	if not all then return nil, "noRecipe", out end
	return out, nil, out
end

-- Whether the button can be drawn at all: { ok, why ("build", "noRecipe"),
-- detail (findRecipe's why), recipe }. Worked out once a Lua state when it
-- can (the build does not change, nor base's recipes once loaded), and
-- again at each terminal.refresh while it cannot (the panel's file read
-- later). A recipe's draw reads only the result (no pairs over
-- package.loaded each frame).
function terminal.available()
	if T.avail then return T.avail end
	return terminal.refresh()
end

function terminal.refresh()
	if T.avail and T.avail.ok then return T.avail end
	local known = terminal.checkBuild()
	if not known then
		-- (another build: nothing of base's is looked at)
		T.avail = { ok = false, why = "build" }
		return T.avail
	end
	local r, why, found = terminal.findRecipe()
	T.id = found and found.id or nil
	T.present = found and found.present or nil
	T.loadedKey = found and found.key or nil
	if not r then
		if not T.availWarned then
			T.availWarned = true
			log("norecipe", "the terminal button is not drawn: base's Select Terminals not found (" .. tostring(why) .. ")",
				"warn", { build = T.build, id = T.id, why = why })
		end
		T.avail = { ok = false, why = "noRecipe", detail = why }
		return T.avail
	end
	T.avail = { ok = true, recipe = r.recipe }
	return T.avail
end

-- The station groups a stop row of the planner's list stands for in group
-- g of plan p: stop "hub" (the group's own first stop g.start, else the
-- hub's station group and the street stop it got, else the stop that is
-- the hub, as the list's hub row and e2e_proto.linestops label them) or a
-- stop id (its entity). Returns a set, or nil and why ("noHub", "noStop",
-- "notPlaced").
function terminal.stationGroups(p, g, stop)
	local set = {}
	if type(p) ~= "table" or type(g) ~= "table" then return nil, "noStop" end
	if stop == "hub" then
		if type(g.start) == "table" and g.start.group ~= nil then
			set[g.start.group] = true
		elseif type(p.hub) == "table" and p.hub.kind == "cand" then
			if p.hub.id ~= nil then set[p.hub.id] = true end
			if p.hub.busStop ~= nil then set[p.hub.busStop] = true end
		elseif type(p.hub) == "table" and p.hub.kind == "stop" then
			for _, s in ipairs(p.stops or {}) do
				if s.id == p.hub.id and s.entity ~= nil then set[s.entity] = true end
			end
		end
		if next(set) == nil then return nil, "noHub" end
		return set
	end
	for _, s in ipairs(p.stops or {}) do
		if s.id == stop then
			if s.entity == nil then return nil, "notPlaced" end
			set[s.entity] = true
			return set
		end
	end
	return nil, "noStop"
end

-- Where a line stops at the station groups set, from its stops as
-- read.lineStops lists them ({ {group, waypoints} } in the line's order):
-- { {stopIndex (0-based, stops only), stopNumber (1-based, the waypoints
-- counted as base's line manager counts them: a stop's waypoints follow
-- it), stopCount (stops and waypoints), stationGroup} }, the line's order.
-- A stop whose waypoints were not read counts none (unread set in each).
function terminal.visitsOf(stops, set)
	local out = {}
	if type(stops) ~= "table" or type(set) ~= "table" then return out end
	local count, unread = 0, false
	for _, st in ipairs(stops) do
		local w = type(st) == "table" and st.waypoints or nil
		if type(w) ~= "number" then unread = true; w = 0 end
		count = count + 1 + w
	end
	local number = 1
	for i, st in ipairs(stops) do
		local g = type(st) == "table" and st.group or nil
		if g ~= nil and set[g] then
			out[#out + 1] = { stopIndex = i - 1, stopNumber = number, stopCount = count, stationGroup = g,
				unread = unread or nil }
		end
		local w = type(st) == "table" and st.waypoints or nil
		number = number + 1 + (type(w) == "number" and w or 0)
	end
	return out
end

-- The visits of row stop (a stop id or "hub") of group g: every stop of
-- its game lines at the row's station groups, line by line (k: g.lines'
-- index), each line in its order: { {line, k, stopIndex, stopNumber,
-- stopCount, stationGroup} }. lineStops(k) gives line k's stops
-- (read.lineStops' form). nil and why ("notBuilt": no game line;
-- stationGroups' whys; "noLine": no line read).
function terminal.visits(p, g, stop, lineStops)
	if type(g) ~= "table" or not g.built or type(g.lines) ~= "table" or #g.lines == 0 then return nil, "notBuilt" end
	local set, why = terminal.stationGroups(p, g, stop)
	if not set then return nil, why end
	local out, read = {}, 0
	for k, line in ipairs(g.lines) do
		local ok, stops = pcall(lineStops, k, line)
		if ok and type(stops) == "table" then
			read = read + 1
			for _, v in ipairs(terminal.visitsOf(stops, set)) do
				v.line, v.k = line, k
				out[#out + 1] = v
			end
		end
	end
	if read == 0 then return nil, "noLine" end
	return out
end

-- What a stop row shows (spec 3.6, the plan §4.1-§4.3): { shown, why (no
-- button: "notBuilt" the group has no game line, "notOnLine" its game
-- lines do not stop there now (a changed group's stop added since too),
-- "oneTerminal" every station group it stops at there has one platform,
-- "build" a build not in terminal.BUILDS, "noRecipe" base's popover not
-- found; also stationGroups' and "noLine"), visits (the stops the button
-- acts on: terminal.visits' less those at a one-platform station group) }.
-- Pure Lua on what the planner read last (m.live: refreshLive's line
-- stops and platforms), so a recipe can ask it. The game line's stops,
-- not the list's order: a changed group's list numbers the stops after
-- its build (spec 11.29 1).
function terminal.row(m, g, stop)
	local live = type(m) == "table" and type(m.live) == "table" and m.live or {}
	local ls = type(live.lineStops) == "table" and type(g) == "table" and live.lineStops[g.id] or nil
	local vs, why = terminal.visits(m and m.state, g, stop, function(k) return type(ls) == "table" and ls[k] or nil end)
	if not vs then return { shown = false, why = why, visits = {} } end
	local avail = terminal.available()
	if not avail.ok then return { shown = false, why = avail.why, visits = {} } end
	if #vs == 0 then return { shown = false, why = "notOnLine", visits = {} } end
	-- a station group with one platform: base greys its button
	-- (line_manager_panel.tl 63-84 [ソース]) and the game shows no tooltip
	-- on a grey one [計測], so nothing to press. A
	-- count not read (0, nil) keeps the button: base's popover lists what
	-- there is
	local platforms = type(live.platforms) == "table" and live.platforms or {}
	local kept = {}
	for _, v in ipairs(vs) do
		if platforms[v.stationGroup] ~= 1 then kept[#kept + 1] = v end
	end
	if #kept == 0 then return { shown = false, why = "oneTerminal", visits = {} } end
	return { shown = true, visits = kept }
end

-- The menu's words of each visit of a row with more than one (the plan
-- §4.3), from the game lines' shape as read last (m.live.lineStops), not
-- the plan's kind: a group built both ways and made an out-and-back since
-- (changed) still runs both ways, and a line turned round (rotate) does
-- not start at its hub.
-- - Two lines, one the other reversed (turned round or not): the
--   direction of each as turnOf(m, g, k) answers it (model.lineTurn's
--   "cw" / "ccw": BHP_SEC_DIR_CW, _CCW), the words the section's line rows
--   use; none without turnOf.
-- - A line that runs out and back (its stops read the same both ways
--   from two of them, its ends) with one end at the row's group's hub
--   (stationGroups' "hub"): a stop between the hub and the turn going
--   away from the hub "Out", coming back "Back" (BHP_REC_GO, _BACK).
-- - Else none (a loop stopping there twice: the stop's number alone).
-- Returns { {dir = key or nil, n = stopNumber, line, k, stopIndex} } in
-- the visits' order.
local function groupsOf(stops)
	local out = {}
	if type(stops) ~= "table" then return nil end
	for i, st in ipairs(stops) do
		local g = type(st) == "table" and st.group or nil
		if g == nil then return nil end
		out[i] = g
	end
	if #out == 0 then return nil end
	return out
end
-- whether b is a turned round a (a rotation of a reversed)
local function reversed(a, b)
	local n = #a
	if n ~= #b or n < 2 then return false end
	for r = 0, n - 1 do
		local same = true
		for i = 1, n do
			if a[i] ~= b[(r - i) % n + 1] then same = false break end
		end
		if same then return true end
	end
	return false
end
-- the positions (1-based) of an out-and-back line's two ends, or nil: the
-- line reads the same going either way from one of its stops
local function ends(seq)
	local n = #seq
	if n < 2 or n % 2 ~= 0 then return nil end
	for a = 1, n / 2 do
		local same = true
		for d = 1, n / 2 do
			if seq[(a - 1 + d) % n + 1] ~= seq[(a - 1 - d) % n + 1] then same = false break end
		end
		if same then return a, a + n / 2 end
	end
	return nil
end
function terminal.menuItems(m, g, visits, turnOf)
	local out = {}
	local ls = type(m) == "table" and type(m.live) == "table" and type(m.live.lineStops) == "table"
		and type(g) == "table" and m.live.lineStops[g.id] or nil
	local seqs = {}
	if type(ls) == "table" and type(g) == "table" and type(g.lines) == "table" then
		for k = 1, #g.lines do seqs[k] = groupsOf(ls[k]) end
	end
	local bothWays = type(g) == "table" and type(g.lines) == "table" and #g.lines == 2
		and seqs[1] ~= nil and seqs[2] ~= nil and reversed(seqs[1], seqs[2])
	local hubSet = nil
	if type(m) == "table" and type(g) == "table" then hubSet = terminal.stationGroups(m.state, g, "hub") end
	for i, v in ipairs(type(visits) == "table" and visits or {}) do
		local dir = nil
		if bothWays then
			local way = turnOf and turnOf(m, g, v.k) or nil
			dir = way == "cw" and "BHP_SEC_DIR_CW" or way == "ccw" and "BHP_SEC_DIR_CCW" or nil
		else
			local seq = seqs[v.k]
			local e1, e2 = nil, nil
			if seq then e1, e2 = ends(seq) end
			local hubAt = nil
			if e1 and hubSet then
				local h1, h2 = hubSet[seq[e1]] == true, hubSet[seq[e2]] == true
				if h1 ~= h2 then hubAt = h1 and e1 or e2 end
			end
			if hubAt and type(v.stopIndex) == "number" then
				local n = #seq
				local off = (v.stopIndex + 1 - hubAt) % n
				if off > 0 and off < n / 2 then dir = "BHP_REC_GO"
				elseif off > n / 2 then dir = "BHP_REC_BACK" end
			end
		end
		out[i] = { dir = dir, n = v.stopNumber, line = v.line, k = v.k, stopIndex = v.stopIndex }
	end
	return out
end

-- A Revision of the game (api.engine.getRevision: { num = {...} },
-- engine.d.tl 15-17 [ソース]) as one comparable string: every field of num
-- (up to REV_FIELDS), "a:b:c". Not num[1] alone: base compares num[1] where
-- it asks whether an entity was made again (view_manager.tl 161 [ソース]),
-- and a line rewritten by makeLineUpdateCmd keeps it; num[3] went up by 3
-- on each rewrite and stayed on lines not touched [計測 40460, T5,
-- BHP-100]. Which field moves may differ in
-- another build, so all are compared. nil when none reads.
function terminal.revisionKey(rev)
	local parts = {}
	pcall(function()
		local num = rev.num
		local n = #num
		for i = 1, math.min(n, terminal.REV_FIELDS) do
			local x = num[i]
			parts[#parts + 1] = type(x) == "number" and tostring(x) or "?"
		end
	end)
	if #parts == 0 then return nil end
	return table.concat(parts, ":")
end

-- The line base's TerminalSelection reads (commonParams.lineState:old(),
-- each step through its useStepState [ソース: line_manager_panel.tl
-- 148-149]): line_util.getReactLineFromGameState(line), read again when
-- the line's revision changed (terminal.revisionKey: BHP-100, the popover's
-- mark stayed on the old platform after a change), after a change this
-- popover sent went through (stale(), the game's answer), or after
-- LINE_KEEP s when the revision does not read. nil when the line does not
-- read (the popover then draws nothing, as base's).
function terminal.lineState(line)
	local memo = { rev = nil, at = nil, value = nil, read = false }
	local ls = {}
	ls.old = function()
		local okR, rev = call("revision", line)
		rev = okR and terminal.revisionKey(rev) or nil
		local okN, now = call("now")
		now = okN and type(now) == "number" and now or nil
		local fresh = memo.read and ((rev ~= nil and rev == memo.rev)
			or (rev == nil and memo.rev == nil and now ~= nil and memo.at ~= nil and now - memo.at >= 0
				and now - memo.at < terminal.LINE_KEEP))
		if not fresh then
			local ok, v = call("reactLine", line)
			memo.value = ok and v or nil
			memo.rev, memo.at, memo.read = rev, now, true
			T.lineReads = T.lineReads + 1
		end
		return memo.value
	end
	ls.stale = function() memo.read = false end
	return ls
end

-- The 0-based stop index of the stop at stopNumber of a react line's path
-- (stops and waypoints, 1-based), nil when no stop is there.
function terminal.stopIndexOf(path, stopNumber)
	if type(stopNumber) ~= "number" then return nil end
	local idx, found = -1, nil
	local ok = pcall(function()
		for n = 1, stopNumber do
			local via = path[n]
			if via == nil then return end
			if via.stop ~= nil then
				idx = idx + 1
				if n == stopNumber then found = idx end
			end
		end
	end)
	if not ok then return nil end
	return found
end

-- Whether station1, terminal1 (1-based) is a platform of station group
-- group (env.terminals): true, or false and why ("badStation",
-- "badTerminal", "unread": the group's platforms not read).
function terminal.validTerminal(group, station1, terminal1)
	if group == nil then return false, "unread" end
	local ok, list = call("terminals", group)
	if not ok or type(list) ~= "table" then return false, "unread" end
	local n = list[station1]
	if type(station1) ~= "number" or type(n) ~= "number" then return false, "badStation" end
	if type(terminal1) ~= "number" or terminal1 < 1 or terminal1 > n or terminal1 % 1 ~= 0 then
		return false, "badTerminal"
	end
	return true
end

local function keep(list, e)
	list[#list + 1] = e
	while #list > terminal.SENT_KEPT do table.remove(list, 1) end
end

-- Sends one change of ctx's line at stopNumber, as the popover's two
-- functions ask (op "main": change { station, terminal } 1-based in, the
-- game's 0-based out; op "alt": the stop's alternatives { station,
-- terminal, add }). The line is made again as BHP's rotate makes it
-- (build.setStopPlatform: every stop, waypoint and setting kept, only that
-- stop's platform or alternatives changed; base's own way differs between
-- the builds, the plan §4.4). Not sent: while BHP builds or rewrites a
-- line (ctx.busy(): "busy"), a waypoint's number ("noStop"), a stop not
-- the one the row picked ("mismatch": the popover's number is the line's
-- as read when it opened). Returns the record entry (state.termPopover.
-- sent), whose ok and why are set once the game answers. A failure is one
-- warn line (each key once) and the record; nothing on the screen (base's
-- popover shows none either).
function terminal.change(ctx, lineState, op, stopNumber, a)
	T.n = T.n + 1
	local e = { n = T.n, op = op, line = ctx.line, stopNumber = stopNumber, ok = nil }
	keep(T.sent, e)
	local function refuse(why, warn, data)
		e.ok, e.why = false, why
		if warn then log(why, "terminal change of line " .. tostring(ctx.line) .. " stop " .. tostring(stopNumber)
			.. " not sent: " .. why, "warn", data) end
		record({ what = "change", op = op, line = ctx.line, stopNumber = stopNumber, ok = false, why = why })
		return e
	end
	if type(ctx.busy) == "function" then
		local okB, b = pcall(ctx.busy)
		if okB and b then return refuse("busy", false) end
	end
	local reactLine = nil
	if lineState then
		local okO, v = pcall(lineState.old)
		if okO then reactLine = v end
	end
	local idx, via = nil, nil
	if type(reactLine) == "table" then
		idx = terminal.stopIndexOf(reactLine.path, stopNumber)
		pcall(function() via = reactLine.path[stopNumber] end)
	elseif stopNumber == ctx.stopNumber then
		idx = ctx.stopIndex
	end
	e.stopIndex = idx
	local viaGroup = nil
	pcall(function() viaGroup = via.stop.stationGroup end)
	if idx ~= nil and stopNumber == ctx.stopNumber and (idx ~= ctx.stopIndex
		or (viaGroup ~= nil and ctx.stationGroup ~= nil and viaGroup ~= ctx.stationGroup)) then
		return refuse("mismatch", true, { line = ctx.line, stopNumber = stopNumber, stopIndex = idx,
			picked = ctx.stopIndex, group = viaGroup, pickedGroup = ctx.stationGroup })
	end
	if idx == nil then return refuse("noStop", true, { line = ctx.line, stopNumber = stopNumber }) end
	local change
	if op == "alt" then
		-- the one added or taken off; the list it goes on is the line's when
		-- sent (build.setStopPlatform), so two in a row keep both
		local x = { station = a.station - 1, terminal = a.terminal - 1 }
		change = a.add and { altAdd = x } or { altRemove = x }
		e.add = a.add == true
	else
		change = { station = a.station - 1, terminal = a.terminal - 1 }
	end
	e.station, e.terminal = a.station, a.terminal
	local okS, err = call("send", ctx.line, idx, change, ctx.kind, function(ok, why, info)
		e.ok, e.why = ok == true, why
		if type(info) == "table" then
			e.before, e.after, e.copied = info.before, info.after, info.copied
		end
		-- the popover reads the line again at once (BHP-100), not only
		-- when the revision says so
		if e.ok and lineState and type(lineState.stale) == "function" then pcall(lineState.stale) end
		record({ what = "change", op = op, line = ctx.line, stopIndex = idx, stopNumber = stopNumber,
			ok = e.ok, why = why, before = e.before, after = e.after })
		if e.ok then
			log("changed", "terminal changed: line " .. tostring(ctx.line) .. " stop " .. tostring(idx), "info",
				{ line = ctx.line, stopIndex = idx, op = op })
			if type(ctx.onChanged) == "function" then pcall(ctx.onChanged) end
		else
			log("send", "terminal change of line " .. tostring(ctx.line) .. " stop " .. tostring(idx) .. " failed: "
				.. tostring(why), "warn", { line = ctx.line, stopIndex = idx, why = why })
		end
	end)
	if not okS then
		e.ok, e.why = false, "error"
		log("send", "terminal change of line " .. tostring(ctx.line) .. " failed: " .. tostring(err), "warn",
			{ line = ctx.line, stopIndex = idx })
	end
	return e
end

-- commonParams as base's TerminalSelection reads them: lineState,
-- changeMainTerminal(stopNumber, stationIndex1, terminalIndex1),
-- selectAlternativeTerminal(stopNumber, stationIndex1, terminalIndex1,
-- add) (1-based, as base's popover calls them: manager_window.tl
-- 7156-7187 in 40460 [ソース]), iconPaths. The calls send through
-- terminal.change and return its entry (base's popover takes no result
-- and reads the change from the line).
function terminal.common(ctx)
	local ls = terminal.lineState(ctx.line)
	return {
		lineState = ls,
		changeMainTerminal = function(stopNumber, station1, terminal1)
			return terminal.change(ctx, ls, "main", stopNumber, { station = station1, terminal = terminal1 })
		end,
		selectAlternativeTerminal = function(stopNumber, station1, terminal1, add)
			return terminal.change(ctx, ls, "alt", stopNumber, { station = station1, terminal = terminal1, add = add == true })
		end,
		iconPaths = terminal.ICONS,
	}
end

-- A window of another kind in the one slot (terminal.addPopover: the
-- vehicle row's menu, vehmenu.lua) hears that it went: me.onClosed(why),
-- its own state then put back. Its failure is no failure of the close.
local function closedHook(me, why)
	if type(me) == "table" and type(me.onClosed) == "function" then pcall(me.onClosed, why) end
end

-- Closes the popover or menu this module opened (its own key: other mods'
-- and base's popovers stay), or the window of another kind open in its
-- slot (terminal.addPopover). why: what closed it (the record). true when
-- one was open.
function terminal.close(why)
	local c = terminal.current
	terminal.current = nil
	T.menu = nil
	if not c then return false end
	-- (the close a stop row's button toggles on: this module's own windows
	-- only, not another kind's, such as the vehicle row's menu)
	if c.kind == "terminal" or c.kind == "menu" then
		local okN, now = call("now")
		T.closed = { group = c.group, row = c.row, why = why, at = okN and type(now) == "number" and now or nil }
	end
	local okW, w = call("windows")
	if okW and w then pcall(w.removeWindow, c.recipe, c.key) end
	record({ what = "close", key = c.key, kind = c.kind, why = why })
	closedHook(c, why)
	return true
end

local function where(x, y)
	if type(x) ~= "number" or type(y) ~= "number" or x ~= x or y ~= y then return terminal.X, terminal.Y end
	return x, y
end

-- addWindow of base's PopoverWindow under a new key; me: what
-- terminal.current is while it is open. true, or false and why.
-- One window at a time, whatever its kind: the one open before is closed
-- first. Also for another module's window (the vehicle row's menu,
-- vehmenu.lua: me.kind "vehmenu", with me.onClosed), which then shares
-- only this slot and the host recipe, none of the stop rows' state (the
-- build list, the menu's rows, the toggle's last close).
local function addPopover(me, args)
	local okW, windows = call("windows")
	local okP, popover = call("popover")
	if not okW or not windows or not okP or not popover then return false, "noWindow" end
	terminal.close("again")
	T.opens = T.opens + 1
	me.key = terminal.KEY_PREFIX .. tostring(T.opens)
	me.recipe = popover
	-- the content in BHP's host recipe (ui.lua's BhpTermHost, set by the
	-- window: terminal.hostRecipe), which tells this module when the
	-- window is gone however it went (terminal.unmounted: base's own
	-- removeAllWindows(PopoverWindow), line_manager_panel.tl 92, 112,
	-- manager_window.tl 3612, 3694, takes every PopoverWindow of the one
	-- default window container, this one too, without its onClose
	-- [ソース 40444: game.tl 128, 213, 234, 652]) and steps it
	-- (terminal.step)
	-- The params stay the popover's own, BHP's two fields added (bhpInner:
	-- the recipe, bhpMe; the host hands the recipe a copy without them):
	-- Auto Assign Terminals (a changed copy of that mod,
	-- auto_assign_terminals_custom) puts its refresh button on a popover
	-- whose params have lineEntity, stopIndex, stopCount, commonParams and
	-- no pos (aat_eow.script.lua 412-439 [ソース]), the plan's B13
	if type(terminal.hostRecipe) == "function" or type(terminal.hostRecipe) == "table" then
		local p = {}
		for k, v in pairs(args.params or {}) do p[k] = v end
		p.bhpInner, p.bhpMe = args.recipe, me
		args.params = p
		args.recipe = terminal.hostRecipe
	end
	args.onClose = function()
		-- base's own close (a click outside, the back key): its own window
		-- by its key whatever is open now (its content may have been
		-- unmounted and drawn again, terminal.unmounted forgot it, and its
		-- window still stands)
		if terminal.current == me then
			terminal.close("onClose")
		else
			local okW2, w = call("windows")
			if okW2 and w then pcall(w.removeWindow, popover, me.key) end
			record({ what = "close", key = me.key, kind = me.kind, why = "onCloseNotOpen" })
		end
	end
	local ok, err = pcall(function() windows.addWindow(popover, me.key, args) end)
	if not ok then return false, "pcall:" .. tostring(err) end
	terminal.current = me
	return true
end
terminal.addPopover = addPopover

local function refused(ctx, why)
	T.why = why
	record({ what = "notOpened", line = ctx and ctx.line, stopIndex = ctx and ctx.stopIndex, build = T.build,
		id = T.id, why = why })
	if why ~= "build" and why ~= "noRecipe" then
		log("open:" .. tostring(why):sub(1, 40), "Select Terminals did not open: " .. tostring(why), "warn",
			{ line = ctx and ctx.line, build = T.build, id = T.id })
	end
	return false, why
end

-- Opens base's TerminalSelection for ctx (a visit of terminal.row, with
-- kind, group, row, visit, busy, onChanged) at x, y (shares of the screen:
-- the button's bottom left, as base's stop row opens it,
-- line_manager_panel.tl 783 [ソース]; the game keeps it on the screen
-- [計測 T2: asked at y 0.9, its top came at 0.78]). true, or false and why
-- ("build", "noRecipe", "noWindow", "pcall:<error>"). Main thread only.
function terminal.open(ctx, x, y)
	local avail = terminal.refresh()
	if not avail.ok then return refused(ctx, avail.why) end
	local okT, title = call("title")
	x, y = where(x, y)
	-- (kept with it: the e2e's termset calls the same functions a click in
	-- the open popover calls)
	local me = { kind = "terminal", ctx = ctx, common = terminal.common(ctx), group = ctx.group, row = ctx.row }
	local ok, why = addPopover(me, {
		recipe = avail.recipe,
		params = {
			lineEntity = ctx.line,
			stopNumber = ctx.stopNumber,
			stopIndex = ctx.stopIndex,
			stopCount = ctx.stopCount,
			-- no problem arrows: the planner shows its own (the plan §12 6)
			index2problems = {},
			commonParams = me.common,
		},
		x = x,
		y = y,
		windowTitle = okT and type(title) == "string" and title or nil,
		windowClass = terminal.WINDOW_CLASS,
	})
	if not ok then return refused(ctx, why) end
	T.why = nil
	T.stop = { line = ctx.line, k = ctx.k, stopIndex = ctx.stopIndex, stopNumber = ctx.stopNumber,
		stopCount = ctx.stopCount, group = ctx.group, row = ctx.row, visit = ctx.visit }
	record({ what = "opened", line = ctx.line, stopIndex = ctx.stopIndex, stopNumber = ctx.stopNumber, build = T.build,
		id = T.id, key = me.key })
	log("opened", "Select Terminals opened: line " .. tostring(ctx.line) .. " stop " .. tostring(ctx.stopNumber),
		"info", { line = ctx.line, stopNumber = ctx.stopNumber, build = T.build, id = T.id })
	return true
end

-- The small menu of a row with two stops or more (the plan §4.3): one
-- line a visit (items: { {text, ctx} }), each opening that stop's
-- Select Terminals at the same place. recipe: BHP's own (ui.lua's
-- BhpTermMenu, set by the window: terminal.menuRecipe), drawn in base's
-- PopoverWindow (no other window kind is made). true, or false and why
-- (also "noMenu": no recipe).
terminal.menuRecipe = nil
terminal.hostRecipe = nil
function terminal.openMenu(items, x, y, owner)
	local avail = terminal.refresh()
	local first = type(items) == "table" and items[1] and items[1].ctx or nil
	if not avail.ok then return refused(first, avail.why) end
	if type(terminal.menuRecipe) ~= "function" and type(terminal.menuRecipe) ~= "table" then
		return refused(first, "noMenu")
	end
	x, y = where(x, y)
	owner = type(owner) == "table" and owner or {}
	local me = { kind = "menu", group = owner.group, row = owner.row }
	local rows = {}
	for i, it in ipairs(items or {}) do
		local ctx = it.ctx
		rows[i] = { text = it.text, pick = function()
			-- this menu goes, the stop's popover comes at its place
			terminal.open(ctx, x, y)
		end }
	end
	me.rows = rows
	local ok, why = addPopover(me, { recipe = terminal.menuRecipe, params = { items = rows }, x = x, y = y,
		windowClass = terminal.MENU_CLASS })
	if not ok then return refused(first, why) end
	T.why = nil
	local plain = {}
	for i, it in ipairs(items or {}) do
		local c = it.ctx or {}
		plain[i] = { text = it.text, line = c.line, k = c.k, stopIndex = c.stopIndex, stopNumber = c.stopNumber }
	end
	T.menu = plain
	T.stop = first and { group = first.group, row = first.row } or nil
	record({ what = "menu", line = first and first.line, items = #plain, key = me.key })
	return true
end

-- The open menu's line i pressed (the e2e's termpick; the menu's button
-- calls the same pick): true, or false and why ("noMenu", "noItem").
function terminal.pick(i)
	local c = terminal.current
	if not c or c.kind ~= "menu" or type(c.rows) ~= "table" then return false, "noMenu" end
	local r = c.rows[i]
	if not r then return false, "noItem" end
	r.pick()
	return true
end

-- The host recipe's unmount (ui.lua BhpTermHost): the window me was in is
-- gone. When it is still the open one (base removed it: its own
-- removeAllWindows, not this module's close), this module forgets it, so
-- state.termPopover does not say open. true then.
function terminal.unmounted(me)
	if me == nil or terminal.current ~= me then return false end
	terminal.current = nil
	T.menu = nil
	record({ what = "close", key = me.key, kind = me.kind, why = "unmounted" })
	closedHook(me, "unmounted")
	return true
end

-- The host recipe's step: the open popover's line does not read any more
-- (the line was removed) closes it at once, not at the next refreshLive
-- (2 s). Base's lineState is read the same way
-- each step (memoised by the revision, terminal.lineState). true when
-- closed.
function terminal.step(me)
	if me == nil or terminal.current ~= me or me.kind ~= "terminal" or type(me.common) ~= "table" then return false end
	local ok, v = pcall(me.common.lineState.old)
	if ok and v ~= nil then return false end
	return terminal.close("lineGone")
end

-- Whether a press of row's button (group, row) only closes: the popover
-- or menu opened from that row is open (closed now), or base closed it
-- on this very press (terminal.TOGGLE_GAP). true when it closed.
function terminal.toggleOff(group, row)
	local c = terminal.current
	if c and (c.kind == "terminal" or c.kind == "menu") and c.group == group and c.row == row then
		terminal.close("toggle")
		return true
	end
	local k = T.closed
	if k and k.why == "onClose" and k.group == group and k.row == row and k.at ~= nil then
		local okN, now = call("now")
		if okN and type(now) == "number" and now - k.at >= 0 and now - k.at < terminal.TOGGLE_GAP then
			T.closed = nil
			record({ what = "toggle", group = group, row = row })
			return true
		end
	end
	return false
end

-- The popover's line gone from every group of the plan, or the group no
-- longer built (refreshLive, every 2 s): closed (the plan §4.5). A group
-- changed since keeps its lines, so its popover stays. true when closed.
function terminal.prune(m)
	local c = terminal.current
	if not c or c.kind ~= "terminal" or not c.ctx then return false end
	local line = c.ctx.line
	for _, g in ipairs(type(m) == "table" and type(m.state) == "table" and m.state.groups or {}) do
		if g.built then
			for _, l in ipairs(g.lines or {}) do
				if l == line then return false end
			end
		end
	end
	return terminal.close("lineGone")
end

-- state.termPopover: a plain copy (the state's save data takes no
-- function nor userdata)
function terminal.read()
	local sent = {}
	for i, e in ipairs(T.sent) do
		local c = {}
		for k, v in pairs(e) do c[k] = v end
		sent[i] = c
	end
	local present = nil
	if type(T.present) == "table" then
		present = {}
		for i, v in ipairs(T.present) do present[i] = v end
	end
	local function copy(t)
		if type(t) ~= "table" then return nil end
		local o = {}
		for k, v in pairs(t) do o[k] = v end
		return o
	end
	local menu = nil
	if type(T.menu) == "table" then
		menu = {}
		for i, it in ipairs(T.menu) do menu[i] = copy(it) end
	end
	local builds = {}
	for i, b in ipairs(terminal.BUILDS) do builds[i] = b end
	-- (the vehicle row's menu in the slot is no Select Terminals: state.vehMenu)
	local c = terminal.current
	if c and c.kind ~= "terminal" and c.kind ~= "menu" then c = nil end
	return { open = c ~= nil, kind = c and c.kind or nil, key = c and c.key or nil,
		build = T.build, buildOk = T.buildOk, builds = builds, id = T.id, present = present, loadedKey = T.loadedKey,
		available = T.avail and T.avail.ok or nil, availWhy = T.avail and (T.avail.detail or T.avail.why) or nil,
		why = T.why, stop = copy(T.stop), menu = c and c.kind == "menu" and menu or nil,
		sent = sent, lineReads = T.lineReads, opens = T.opens }
end

return terminal
