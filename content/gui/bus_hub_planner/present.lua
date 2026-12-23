-- Bus Hub Planner: small display rules shared by the window (pure Lua).
local present = {}

present.OCC_HIGH, present.OCC_LOW = 90, 30

-- "hi" from 90 %, "lo" below 30 %, "" otherwise (bhp.css.lua colours).
function present.occClass(pct)
	if type(pct) ~= "number" or pct ~= pct then return "" end
	if pct >= present.OCC_HIGH then return "hi" end
	if pct < present.OCC_LOW then return "lo" end
	return ""
end

-- v when it is a finite number, else nil (NaN, inf, tables, userdata).
function present.num(v)
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
	return v
end

-- The count of one cargo type from getVehicleSimEntitiesCount. Its tealdef
-- says integer, but the game returned an array per cargo type (37 zeros,
-- in an e2e), so a table is read at cargoId + 1, like
-- config.capacities. A missing or odd element is nil (unknown), not 0, so
-- the window shows no occupancy rather than a wrong 0 %.
function present.cargoCount(n, cargoId)
	if type(n) == "table" then
		if type(cargoId) ~= "number" then return nil end
		local ok, v = pcall(function() return n[cargoId + 1] end)
		return ok and present.num(v) or nil
	end
	return present.num(n)
end

-- Occupancy in whole percent, nil when the capacity is unknown.
function present.occupancy(passengers, capacity)
	passengers, capacity = present.num(passengers), present.num(capacity)
	if not passengers or not capacity or capacity <= 0 then return nil end
	return math.floor(math.max(0, passengers) / capacity * 100 + 0.5)
end

-- The kind of vehicle a group's lines lock it to (spec 3.6, 11.7: a group
-- whose line is running must not look as if bus or tram could be chosen):
-- "bus" or "tram" when its vehicles (read.lineVehicles: { kind }) are of
-- that kind only, nil when none run (either may be chosen) or both do (a
-- line rebuilt with the other kind by an older version: either, as before).
function present.modeLock(vehicles)
	local bus, tram = 0, 0
	for _, v in ipairs(type(vehicles) == "table" and vehicles or {}) do
		if type(v) == "table" then
			if v.kind == "tram" then tram = tram + 1 else bus = bus + 1 end
		end
	end
	if bus > 0 and tram == 0 then return "bus" end
	if tram > 0 and bus == 0 then return "tram" end
	return nil
end

function present.average(list)
	local n, s = 0, 0
	for _, v in ipairs(type(list) == "table" and list or {}) do
		if present.num(v) then
			n, s = n + 1, s + v
		end
	end
	if n == 0 then return nil end
	return math.floor(s / n + 0.5)
end

-- Fills {name} placeholders; unknown ones stay as they are, and all of
-- them with no values (nil): "type(values) == 'table' and values[k]" gave
-- false there, filled in as "false" (BHP-85: "記録 false 回").
function present.format(text, values)
	if type(text) ~= "string" then return "" end
	return (text:gsub("{(%w+)}", function(k)
		local v = nil
		if type(values) == "table" then v = values[k] end
		if v == nil then return "{" .. k .. "}" end
		return tostring(v)
	end))
end

-- Translation with a fallback when the key is missing (the game's _ gives
-- the key back) or _ is not there.
function present.tr(translate, key, fallback)
	if type(translate) == "function" then
		local ok, s = pcall(translate, key)
		if ok and type(s) == "string" and s ~= "" and s ~= key then return s end
	end
	return fallback or key
end

-- From 10 km on without the decimal (spec 11.15 (4)): "99.9 km" made the
-- first line row of a loop both ways wider than the card. The switch is
-- on the rounded value, so 9.96 km is "10 km", not "10.0 km". A space
-- before km, as "4.4 分" and "200 m" beside it (the
-- 2026-12-05 "9.9km" without it, chosen for 1 px of the row, read unlike
-- the rest). No section row draws it since spec 11.39 5 (the length of a
-- round is off the line rows).
function present.km(metres)
	-- NaN and infinity: "%d" of math.huge prints a wrapped integer
	if type(metres) ~= "number" or metres <= 0 or metres ~= metres or metres == math.huge then return "" end
	local km = metres / 1000
	if km >= 9.95 then return string.format("%d km", math.floor(km + 0.5)) end
	return string.format("%.1f km", km)
end

-- Money as the build's button writes it, every digit with "," every three
-- ($950, $311,210; the partial
-- build's dialog said "$311k" while the button said "$311,210"); "-"
-- when not a number (the build reports what the game answered, and it
-- may not).
function present.money(v)
	v = present.num(v)
	if not v then return "-" end
	local sign = v < 0 and "-" or ""
	return sign .. "$" .. present.thousands(math.abs(v))
end

-- A count with "," every three digits (1,632), rounded to a whole number:
-- the people beside the tabs (spec 11.14 (8): "," in every language, the
-- other counts of the window stay as they are). "0" when not a number.
function present.thousands(v)
	v = present.num(v)
	if not v then return "0" end
	local s = tostring(math.floor(math.abs(v) + 0.5))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if out:sub(1, 1) == "," then out = out:sub(2) end
	return (v < 0 and "-" or "") .. out
end

-- Colour between a and b ({r, g, b} 0..1) at t (0..1).
function present.mix(a, b, t)
	t = math.max(0, math.min(1, t))
	return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

function present.hex(h)
	local r, g, b = tostring(h):match("^#?(%x%x)(%x%x)(%x%x)$")
	if not r then return nil end
	return { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }
end

-- The building colours on the map: four steps per use, made for the
-- map's dark ground (spec 11.26 item 12, plan 2). The base town
-- display's mix of
-- district_colors.gres' min and max (what this was before) left level 3 and 4
-- hard to tell apart on the dark ground; these are even steps of OKLab L
-- (homes and shops 0.93 -> 0.66, industry 0.97 -> 0.75). Green homes, blue
-- shops, yellow industry and "darker = higher level" stay as base has them.
-- Level 1 to 4 in order.
present.DISTRICT = {
	R = { "#C3F8C5", "#8CE393", "#4DCC5E", "#14B03A" },
	C = { "#CEEDFF", "#98D2FE", "#6BB3FC", "#4C90FA" },
	I = { "#FEFB97", "#F2DF73", "#E6C24D", "#D9A51F" },
}

-- A building's colour: its use's step for its level. A level not read is
-- 1, one past 1..4 the nearest end, a use not known is a home's (as
-- before the table).
function present.buildingColor(use, level)
	local d = present.DISTRICT[use] or present.DISTRICT.R
	local l = (type(level) == "number" and level == level) and level or 1
	l = math.max(1, math.min(4, math.floor(l + 0.5)))
	return present.hex(d[l])
end

-- The base game's problems of a line (line_vehicle_mgmt/
-- line_manager_panel.tl, LineManagerPanel) [ソース]:
--   problems: api.engine.util.line.getDetailedLineProblems' answer, one
--     list per stop of the line (the stop, then its waypoints), as plain
--     tables { noPath, noPathFromAlternative = {terminal, where},
--     noPathToAlternative, duplicateStop, incompatibleStop }
--   stops: the line's stops in order, { name, terminal (flattened, from 0),
--     waypoints (how many) }
-- The base game's long sentence of a problem (with the terminals) is not
-- made here any more: the section says the problems in BHP's own short
-- rows (spec 6.1, 11.50: the base game's sentences are
-- hard to read, so none or BHP's own).
local WAYPOINT = -1

-- Every leg of a line with a problem (the same problems and stops): { {
-- from, to (the stops' names, a waypoint "Waypoint"), terminalFrom,
-- terminalTo (from 1; nil at a waypoint), why ("noPath",
-- "noPathFromAlternative", "noPathToAlternative", "duplicateStop",
-- "incompatibleStop"), stop (the line's stop the leg belongs to, from 1:
-- a waypoint's leg is its stop's, spec 11.50) } }, for the record, the log
-- (BHP-67: which stops a tram line has no way between) and the e2e's
-- state.warnings[].legs. {} when none.
function present.problemLegs(problems, stops)
	local out = {}
	if type(problems) ~= "table" then return out end
	local names, terms, count = {}, {}, 0
	for _, st in ipairs(type(stops) == "table" and stops or {}) do
		count = count + 1
		names[count] = tostring(st.name or "?")
		terms[count] = type(st.terminal) == "number" and st.terminal or 0
		for _ = 1, (type(st.waypoints) == "number" and st.waypoints or 0) do
			count = count + 1
			names[count] = "Waypoint"
			terms[count] = WAYPOINT
		end
	end
	names[0], terms[0] = names[count], terms[count]
	local index = 0
	for s, segment in ipairs(problems) do
		for _, stop in ipairs(type(segment) == "table" and segment or {}) do
			index = index + 1
			if type(stop) == "table" then
				local why = (stop.duplicateStop == true and "duplicateStop")
					or (stop.incompatibleStop == true and "incompatibleStop")
					or (stop.noPath == true and "noPath")
					or (stop.noPathFromAlternative ~= nil and "noPathFromAlternative")
					or (stop.noPathToAlternative ~= nil and "noPathToAlternative") or nil
				if why then
					local nextIndex = count > 0 and (index + 1) % count or 0
					local tThis, tNext = terms[index], terms[nextIndex]
					out[#out + 1] = { from = names[index] or "?", to = names[nextIndex] or "?", why = why,
						terminalFrom = (type(tThis) == "number" and tThis ~= WAYPOINT) and tThis + 1 or nil,
						terminalTo = (type(tNext) == "number" and tNext ~= WAYPOINT) and tNext + 1 or nil, stop = s }
				end
			end
		end
	end
	return out
end

-- A line's legs with a problem, one a stop (spec 6.1, 11.50: the section's
-- short rows), from the same problems: { { stop (the leg's first stop,
-- from 1: a waypoint's problem is its stop's leg; two in a leg, one leg),
-- kind ("noPath": noPath or a problem of the alternative terminals;
-- "duplicate"; "incompatible"; a path problem first), problem (the path
-- problem's name, nil for the other two) } } in the stops' order. {}
-- when none; nil, junk and userdata give {} (never an error).
local PATH_PROBLEMS = { "noPath", "noPathFromAlternative", "noPathToAlternative" }
function present.lineLegs(problems)
	local out = {}
	if type(problems) ~= "table" then return out end
	for s, segment in ipairs(problems) do
		local path, dup, incompatible = nil, false, false
		if type(segment) == "table" then
			for _, e in ipairs(segment) do
				if type(e) == "table" then
					for _, name in ipairs(PATH_PROBLEMS) do
						local v = e[name]
						if path == nil and ((name == "noPath" and v == true) or (name ~= "noPath" and v ~= nil and v ~= false)) then
							path = name
						end
					end
					if e.duplicateStop == true then dup = true end
					if e.incompatibleStop == true then incompatible = true end
				end
			end
		end
		if path then
			out[#out + 1] = { stop = s, kind = "noPath", problem = path }
		elseif dup then
			out[#out + 1] = { stop = s, kind = "duplicate" }
		elseif incompatible then
			out[#out + 1] = { stop = s, kind = "incompatible" }
		end
	end
	return out
end

-- The short row of one line's problems (spec 6.1, 11.50: BHP's own
-- short warning in place of the base game's long
-- one, no terminal number):
--   legs: the line's legs with a problem in the order the row lists them
--     (the cut legs first, then the others in the stops' order): { kind
--     ("cut", "noPath", "duplicate", "incompatible"), from, to (names),
--     src }
--   o: { T (the window's T: key, values), dir (the head "右回り: " of a
--     loop both ways' line, "" or nil: none), tram (the 経路なし tooltip's
--     words: track and streets, else roads), cutTip (the cut row's tooltip
--     key when the build cannot rewrite it, model.relayFix) }
-- The row names its leg by priority: the first cut leg, else the first
-- 経路なし, else the first 同じ駅, else the first 止まれない停留所 (the last
-- two their own rows only on a line with no leg without a path); "（ほか n
-- 区間）" for the rest, whatever their kind. Its tooltip: the next step,
-- then with two or more legs each leg a line (at most LINE_TIP_LEGS, the
-- rest "ほか n 区間"). Returns { kind, from, to, more, text, tip, legs = {
-- {kind, from, to, src} } }, nil with no leg.
present.LINE_TIP_LEGS = 5
local LINE_TEXT = { cut = "BHP_LINE_CUT", noPath = "BHP_LINE_NOPATH", duplicate = "BHP_LINE_DUP",
	incompatible = "BHP_LINE_INCOMPATIBLE" }
local LINE_RANK = { cut = 1, noPath = 2, duplicate = 3, incompatible = 4 }
function present.lineNote(legs, o)
	if type(legs) ~= "table" then return nil end
	o = type(o) == "table" and o or {}
	local T = o.T or function(s, v) return present.format(s, v) end
	local list = {}
	for _, l in ipairs(legs) do
		if type(l) == "table" and LINE_TEXT[l.kind] then
			list[#list + 1] = { kind = l.kind, from = tostring(l.from or "?"), to = tostring(l.to or "?"), src = l.src }
		end
	end
	if #list == 0 then return nil end
	-- (a same-station or no-stop leg is the row's own only with no leg
	-- without a path; else it is one of "ほか n", spec 6.1, 11.50 補った点 9)
	local pick = list[1]
	for _, l in ipairs(list) do
		if LINE_RANK[l.kind] < LINE_RANK[pick.kind] then pick = l end
	end
	local function one(l) return T(LINE_TEXT[l.kind], { from = l.from, to = l.to }) end
	local more = #list - 1
	local text = (o.dir or "") .. one(pick)
	if more > 0 then text = text .. T("BHP_LINE_MORE", { n = more }) end
	-- (o.cutTip: a cut the build cannot rewrite, model.relayFix)
	local tipKey = (pick.kind == "cut" and o.cutTip) or ({ cut = "BHP_LINE_CUT_TIP", duplicate = "BHP_LINE_DUP_TIP",
		incompatible = "BHP_LINE_INCOMPATIBLE_TIP" })[pick.kind]
		or (o.tram and "BHP_LINE_NOPATH_TIP_TRAM" or "BHP_LINE_NOPATH_TIP_BUS")
	local tip = T(tipKey)
	-- (o.customTip: a tram group on 標準, whose カスタム would lay the track:
	-- a line after the first, spec 6.1 11.51)
	if pick.kind == "noPath" and o.customTip then tip = tip .. "\n" .. T(o.customTip) end
	if #list > 1 then
		for i, l in ipairs(list) do
			if i > present.LINE_TIP_LEGS then
				tip = tip .. "\n" .. T("BHP_LINE_MORE_N", { n = #list - present.LINE_TIP_LEGS })
				break
			end
			tip = tip .. "\n" .. one(l)
		end
	end
	return { kind = pick.kind, from = pick.from, to = pick.to, more = more, text = text, tip = tip, legs = list }
end

-- Whether a stop carries only cargo, from what game_read found there:
--   station: every station of its group is a cargo station
--     (api.engine.util.station.isStationOfType, as base's station list
--     tells Cargo / Passenger / Mixed)
--   passengers, cargo, unknown: how many of its lines carry passengers
--     (also with cargo), cargo only, or nothing known (no vehicles yet)
-- A stop of cargo lines only is one trucks use: the base game's street
-- stops take passengers and cargo (small_stops.script.lua: PASSENGERS and
-- UNIVERSAL), so the station alone does not tell it. A line with no
-- vehicles may become a bus line, so it keeps the stop in; so does a stop
-- with no lines at all.
function present.cargoOnly(info)
	if type(info) ~= "table" then return false end
	if info.station == true then return true end
	local pax = present.num(info.passengers) or 0
	local cargo = present.num(info.cargo) or 0
	local unknown = present.num(info.unknown) or 0
	return cargo > 0 and pax == 0 and unknown == 0
end

-- The stop's tooltip: its name, the people in reach and (the stops tab)
-- the names of the lines that stop there, one per line (none: no list);
-- then note (a line of its own, nil: none: an excluded stop a game line
-- still stops at) and last the mark's actions
-- (present.actionsKey's text, nil: none), as the legend under the map
-- told them before (spec 11.26 5a).
function present.stopTip(name, reachText, lines, note, actions)
	-- (reachText nil: no line of it; the stops tab's)
	local out = tostring(name or "")
	if reachText ~= nil then out = out .. "\n" .. tostring(reachText) end
	for _, l in ipairs(type(lines) == "table" and lines or {}) do
		if type(l) == "string" and l ~= "" then out = out .. "\n" .. l end
	end
	if type(note) == "string" and note ~= "" then out = out .. "\n" .. note end
	if type(actions) == "string" and actions ~= "" then out = out .. "\n" .. actions end
	return out
end

-- The text key of what the mouse does on a mark of the map (spec 11.26 5a:
-- the line that ends its tooltip), only what works there (controls.lua,
-- ui.lua's marks): tab "stops" or "lines", mark
--   "stop": a stop of the plan (in the game or to place, a terminal):
--     stops tab right click = menu (a click does nothing, spec 11.42);
--     lines tab (a stop in a group): click chooses the group, double
--     click makes one, right click the menu
--   "loose": the lines tab's stop in no group: a click does nothing
--     (controls.clickStop "in no group"), a double click makes a group,
--     right click the menu
--   "movable": the stops tab's stop a click takes up now (model.canHold)
--   "excluded": the stops tab's ×: the menu only
--   "hub": the hub's tag or H mark: nothing on either tab (spec 11.42: the
--     stops tab's click showed the stop info, taken down)
-- nil when no action works there (the train stations, the hub).
present.ACTIONS = {
	stops = { stop = "BHP_ACT_MENU", movable = "BHP_ACT_MOVE", excluded = "BHP_ACT_MENU" },
	lines = { stop = "BHP_ACT_LINES", loose = "BHP_ACT_LOOSE" },
}
function present.actionsKey(tab, mark)
	local t = present.ACTIONS[tab == "stops" and "stops" or "lines"]
	return t[mark]
end

-- The text key of a mark's tooltip's second line, the one under its name
-- (present.stopTip's reachText): the lines tab: the stops tab's label's
-- two numbers, the town's and the industry's (BHP_STOP_TIP_TWO, {town}
-- {industry}: the industry's people were missing on the
-- lines tab; words, as a tooltip is a string: no icon in it); the stops tab:
-- what the hover label's two numbers are (spec 11.41 3, BHP_TIP_TWO_NUMBERS),
-- on a mark whose label shows them only: a stop, one to place, a terminal
-- ("stop") and the hub's tag or H when the hub has a stop ("hub" with
-- hasStop). Not the × ("excluded"), not a hub with no stop of its own (its
-- label is its name), not the lines tab's hub (its name only, as before).
function present.reachKey(tab, mark, hasStop)
	if tab == "stops" then
		if mark == "stop" or (mark == "hub" and hasStop) then return "BHP_TIP_TWO_NUMBERS" end
		return nil
	end
	if mark == "hub" then return nil end
	return "BHP_STOP_TIP_TWO"
end

-- A station's name with its kind, "{name} ({kind})": the hub list's
-- entries (the map's train station marks say the name alone, stationName).
-- No name: the kind alone, so a station the game gave no name still says
-- what it is.
function present.stationLabel(name, kindText)
	local kind = tostring(kindText or "")
	if type(name) ~= "string" or name == "" then return kind end
	return name .. " (" .. kind .. ")"
end

-- A station's name alone, the kind only when it has no name: the map's
-- train station marks' tooltip. Their icon already says "station", so the
-- kind after the name read "Bewdley 貨物駅 (駅)" (the kind twice looked
-- odd). The hub list keeps stationLabel: there the kind
-- tells the stations from the bus terminals.
function present.stationName(name, kindText)
	if type(name) ~= "string" or name == "" then return tostring(kindText or "") end
	return name
end

-- Bus or tram for a line of the game (model.readGroups), nil for one that
-- is neither (a train, a ship, a plane). By the vehicles that run on it
-- (veh = { bus, tram, other } by carrier): the most of bus and tram, a tie
-- going to the bus (the planner's default); any other vehicle makes it no
-- bus or tram line. Without vehicles a bus, and no bus or tram line when
-- one of its stops takes neither (stops = per stop what its terminal takes,
-- { bus, tram }, {} when not read): the window picks a tram instead only
-- when a tram depot of the town reaches the line's stops (a tram when a
-- tram depot in the town is connected; linegroups.read's emptyMode).
-- Before, a line whose stops all took
-- trams and one no buses was a tram line; the list put the depot in its
-- place. The line's carriers are not asked: a tram line has ROAD and TRAM
-- [計測, TL081].
function present.lineMode(veh, stops)
	veh = type(veh) == "table" and veh or {}
	local bus, tram, other = present.num(veh.bus) or 0, present.num(veh.tram) or 0, present.num(veh.other) or 0
	if other > 0 then return nil end
	if bus + tram > 0 then return tram > bus and "tram" or "bus" end
	for _, st in ipairs(type(stops) == "table" and stops or {}) do
		local known = type(st) == "table" and (st.bus ~= nil or st.tram ~= nil)
		if known and st.bus ~= true and st.tram ~= true then return nil end
	end
	return "bus"
end

-- A colour as {r, g, b} (0..1, clamped) from what the game or the window
-- has: a list {r, g, b[, a]} (a .gres colour, a saved one) or a Vec3f
-- (x, y, z: a COLOR component, ColorChooserButton's onValueChange). nil
-- when it is neither or a part is no finite number. Reading x on a
-- userdata that has none raises, so the read is guarded.
function present.rgbOf(v)
	local t = type(v)
	if t ~= "table" and t ~= "userdata" then return nil end
	local r, g, b
	local ok = pcall(function()
		if t == "table" and v[1] ~= nil then
			r, g, b = v[1], v[2], v[3]
		else
			r, g, b = v.x, v.y, v.z
		end
	end)
	-- a userdata colour read as a list (base's color_util reads .gres
	-- colours by index)
	if t == "userdata" and not (ok and present.num(r)) then
		ok = pcall(function() r, g, b = v[1], v[2], v[3] end)
	end
	r, g, b = ok and present.num(r), ok and present.num(g), ok and present.num(b)
	if not (r and g and b) then return nil end
	local function clamp(x) return math.max(0, math.min(1, x)) end
	return { clamp(r), clamp(g), clamp(b) }
end

-- Whether two colours are the same to the eye: a COLOR component is
-- float, so 0.35 comes back as 0.3499999940395 (COLOR_EPS per part).
present.COLOR_EPS = 1 / 512
function present.sameRGB(a, b)
	a, b = present.rgbOf(a), present.rgbOf(b)
	if not a or not b then return a == nil and b == nil end
	for i = 1, 3 do
		if math.abs(a[i] - b[i]) > present.COLOR_EPS then return false end
	end
	return true
end

-- The palette's colour nearest to rgb (0..#PALETTE), nil for no colour:
-- the map's marks and swatches are styled per palette colour
-- (bhp.css.lua), so a group read from a game line takes the nearest one
-- there; its route on the map takes the line's own colour. 0 counts too
-- (BHP-74: ipairs began at 1, so a line in 0's own grey took 9's lilac);
-- on a tie the lower index
function present.nearestColor(rgb)
	if type(rgb) ~= "table" then return nil end
	local r, g, b = present.num(rgb[1]), present.num(rgb[2]), present.num(rgb[3])
	if not (r and g and b) then return nil end
	local best, bestD = nil, math.huge
	for i = 0, #present.PALETTE do
		local p = present.PALETTE[i]
		local d = (p[1] - r) ^ 2 + (p[2] - g) ^ 2 + (p[3] - b) ^ 2
		if d < bestD then best, bestD = i, d end
	end
	return best
end

-- what the build or Place stops would change (rgb 0..1, spec 11.8): the
-- map's track still to lay (ui.lua TRACK_PLAN, not drawn since
-- 2026-12-03), the stops tab's rectangles of the stops to place, and the
-- groups' section values that differ from their lines in the game
-- (bhp.css.lua bhp-changed)
present.PLAN_ORANGE = { 1.00, 0.55, 0.10 }
-- the grey of a placed stop in no group, on both tabs' maps and the
-- legend's "路線なし" (model.LOOSE_RGB is this; the kit's NeutralMedium
-- #808080, spec 3.3 2026-12-12: a colour of its own for a stop with no line)
present.LOOSE_RGB = { 0.502, 0.502, 0.502 }
-- a stop the button deletes (the map's rectangles and the legend's "削除"):
-- a full red, told from PLAN_ORANGE beside it (the kit's Negative #f08080
-- was too near it). The same as the lines tab's MAP_COLORS.TRACK_FAIL, which
-- the stops tab does not draw.
present.DELETE_RED = { 0.90, 0.20, 0.20 }
-- where a stop the button moves is still, and where one held was taken
-- from: a frame with nothing in it, white as the kit's NeutralVeryLight (a filled mark beside the orange one of
-- where it goes looked like one stop)
present.MOVE_FROM_RGB = { 0.894, 0.894, 0.894 }

-- Whether the map draws the streets to lay tram track on (orange). Off
-- for now (what matters is whether the route is right,
-- not where track lies or will be laid; the orange goes for now): the
-- orange was the brightest line and hid the routes. Only the drawing stops
-- (ui.lua reads this at each draw); the streets to lay, the section's
-- numbers and the track command stay, so true brings the orange back.
-- Here, not in ui.lua, so a test can turn it on and keep the drawing tested.
present.DRAW_TRACK_LAY = false

-- the group colours (rgb 0..1); 0 = the first, unsorted group
present.PALETTE = {
	[0] = { 0.81, 0.84, 0.89 },
	{ 0.35, 0.66, 1.00 }, { 1.00, 0.56, 0.35 }, { 0.48, 0.83, 0.54 }, { 0.76, 0.55, 1.00 },
	{ 1.00, 0.83, 0.35 }, { 0.31, 0.84, 0.82 }, { 1.00, 0.44, 0.66 }, { 0.71, 0.77, 0.35 },
	{ 0.60, 0.65, 1.00 }, { 0.88, 0.63, 0.44 },
}

-- The map's lines that are not the current group's, darker than they were
-- (spec 11.10: darker streets, the chosen group's line
-- brighter, the others' a little darker). Trial values, to be set by eye in a
-- game; all here so they change in one place. Brightness is the relative
-- luminance (present.luminance), as the spec measured the old ones (the
-- street's 0.48, the groups' 0.36..0.69).
--   ROAD: the streets, a dark grey (0.084) a little over the map's ground
--     (0.056, bhp.css.lua bhp-map); width 3 and alpha 0.9 stay
--   OTHER_LINE: the thin grey lines nobody here made, a little over the
--     street (0.095) and under every palette colour at DIM_OTHER (0.098 to
--     0.18): the room between is small, so whether the three are told
--     apart is to be seen in a game [推測]
--   DIM_OTHER: a group's built solid line and its stops' pieces, when it is
--     not the current group: its colour times this (the same hue). The thin
--     see-through lines (new, changed) keep their colour
present.MAP_COLORS = {
	ROAD = { 0.33, 0.32, 0.30 },
	OTHER_LINE = { 0.335, 0.34, 0.365 },
	DIM_OTHER = 0.55,
	-- a street the window could not lay track or catenary on (ui.lua; the
	-- legend's swatch takes it from here)
	TRACK_FAIL = { 0.90, 0.20, 0.20 },
	-- a one-way street that keeps the current group from a loop both ways
	-- (spec 11.28): the kit's Highlight #ffff31 (base's
	-- daffodil), provisional
	ONEWAY = { 1.0, 1.0, 0x31 / 255 },
	-- its outline, so the yellow reads on the light streets and the
	-- buildings: the kit's BaseVeryDark
	-- #171b1f (base's darkest ground; the darkest the kit has
	-- but black, which base uses for no line)
	ONEWAY_EDGE = { 0x17 / 255, 0x1b / 255, 0x1f / 255 },
}
-- the one-way street's width on the map (UI px) and its outline's on
-- each side: the yellow 4 over a dark ONEWAY_WIDTH + 2 * ONEWAY_EDGE_W,
-- the legend's swatch the same (item 4: the route's own width, so the
-- street reads as wide as the line on it)
present.ONEWAY_WIDTH, present.ONEWAY_EDGE_W = 4, 1

-- The legend under the map (spec 11.26 5a, 3.8; the legend mock): per tab
-- a swatch and a short word each, in order. key: what the e2e reads,
-- text: the word's key, swatch: its CSS class (bhp.css.lua makes it from
-- LEGEND_SWATCHES), icon: an icon drawn on the swatch (section.ICON: the
-- excluded stop's ×, base's window close; a text × before, which sat some
-- 4.5 screen px low, S09), failed:
-- shown only while some street failed (model.trackFailed), oneway:
-- shown only while the current group's first line runs on a one-way street
-- (model.oneWay, spec 11.28). The buildings'
-- swatches are level 3 (spec 3.8; the mock drew level 2);
-- the groups' lines are white as their colours differ by group. nogroup:
-- a placed stop in no group, grey on both tabs (spec 3.3 2026-12-12;
-- shown always, as the other stops' entries).
present.LEGEND = {
	stops = {
		{ key = "homes", text = "BHP_LEG_HOMES", swatch = "bhp-key-R" },
		{ key = "shops", text = "BHP_LEG_SHOPS", swatch = "bhp-key-C" },
		{ key = "industry", text = "BHP_LEG_INDUSTRY", swatch = "bhp-key-I" },
		{ key = "existing", text = "BHP_LEG_EXISTING", swatch = "bhp-key-existing" },
		{ key = "nogroup", text = "BHP_LEG_NOLINE", swatch = "bhp-key-nogroup" },
		{ key = "new", text = "BHP_LEG_NEW", swatch = "bhp-key-new" },
		{ key = "moveFrom", text = "BHP_LEG_MOVE_FROM", swatch = "bhp-key-movefrom", move = true },
		{ key = "excluded", text = "BHP_LEG_EXCLUDED", swatch = "bhp-key-excluded", icon = "x" },
		{ key = "delete", text = "BHP_LEG_DELETE", swatch = "bhp-key-delete", delete = true },
	},
	lines = {
		{ key = "built", text = "BHP_LEG_BUILT", swatch = "bhp-key-built" },
		{ key = "unbuilt", text = "BHP_LEG_UNBUILT", swatch = "bhp-key-unbuilt" },
		{ key = "other", text = "BHP_LEG_OTHER", swatch = "bhp-key-other" },
		{ key = "nogroup", text = "BHP_LEG_NOLINE", swatch = "bhp-key-nogroup" },
		{ key = "failed", text = "BHP_LEG_FAILED", swatch = "bhp-key-failed", failed = true },
		{ key = "oneway", text = "BHP_LEG_ONEWAY", swatch = "bhp-key-oneway", oneway = true,
			inner = "bhp-key-oneway-in" },
	},
}
-- the white of the groups' lines' swatches (the kit's NeutralVeryLight)
local LEGEND_WHITE = { 0.894, 0.894, 0.894 }

-- The legend of a tab ("stops", else the lines tab's): its entries in
-- order, the failed track's only when failed (how many streets failed) is
-- above 0, the one-way streets' only when oneWays (how many the current
-- group's first line runs on, spec 11.28) is. cut (how many streets are
-- red for a built tram line's cut track, spec 3.8, 11.50) above 0 shows
-- the red's one entry too, its word 「線路の無い道」 (BHP_LEG_NOTRACK), no
-- second swatch of the same red. deletes, moves: how many stops the stops
-- tab's button deletes (red) and moves (their old places' frames); each
-- entry only above 0.
function present.legend(tab, failed, oneWays, cut, deletes, moves)
	local out = {}
	local isCut = type(cut) == "number" and cut > 0
	for _, e in ipairs(present.LEGEND[tab == "stops" and "stops" or "lines"]) do
		local shown = true
		if e.failed and not ((type(failed) == "number" and failed > 0) or isCut) then shown = false end
		if e.oneway and not (type(oneWays) == "number" and oneWays > 0) then shown = false end
		if e.delete and not (type(deletes) == "number" and deletes > 0) then shown = false end
		if e.move and not (type(moves) == "number" and moves > 0) then shown = false end
		if shown and e.failed and isCut then
			local c = {}
			for k, v in pairs(e) do c[k] = v end
			c.text = "BHP_LEG_NOTRACK"
			e = c
		end
		if shown then out[#out + 1] = e end
	end
	return out
end

-- Every swatch's class, size (UI px) and colour, for bhp.css.lua: the
-- colours of the map itself, so the legend matches what it names.
function present.legendSwatches()
	local stopRgb = present.PALETTE[0]
	return {
		{ class = "bhp-key-R", size = { 12, 12 }, rgb = present.buildingColor("R", 3) },
		{ class = "bhp-key-C", size = { 12, 12 }, rgb = present.buildingColor("C", 3) },
		{ class = "bhp-key-I", size = { 12, 12 }, rgb = present.buildingColor("I", 3) },
		-- a stop's rectangle (the map's 9 x 3, larger to be seen)
		{ class = "bhp-key-existing", size = { 14, 6 }, rgb = stopRgb },
		{ class = "bhp-key-new", size = { 14, 6 }, rgb = present.PLAN_ORANGE },
		{ class = "bhp-key-delete", size = { 14, 6 }, rgb = present.DELETE_RED },
		{ class = "bhp-key-movefrom", size = { 14, 6 }, rgb = present.MOVE_FROM_RGB, frame = 1 },
		-- a placed stop in no group ("路線なし", spec 3.3 2026-12-12): the map's
		-- grey rectangle on both tabs
		{ class = "bhp-key-nogroup", size = { 14, 6 }, rgb = present.LOOSE_RGB },
		-- the excluded stop's dark mark with its ×: the map's own round
		-- mark (base's chart marker, 16; a square
		-- before), round = its picture tinted, no square ground
		{ class = "bhp-key-excluded", size = { 16, 16 }, rgb = { 0.23, 0.25, 0.29 }, round = true },
		{ class = "bhp-key-built", size = { 24, 4 }, rgb = LEGEND_WHITE },
		{ class = "bhp-key-unbuilt", size = { 24, 2 }, rgb = LEGEND_WHITE },
		{ class = "bhp-key-other", size = { 24, 2 }, rgb = present.MAP_COLORS.OTHER_LINE },
		{ class = "bhp-key-failed", size = { 24, 3 }, rgb = present.MAP_COLORS.TRACK_FAIL },
		-- the dark outline with the yellow in its middle, as the map draws it
		{ class = "bhp-key-oneway", size = { 24, present.ONEWAY_WIDTH + 2 * present.ONEWAY_EDGE_W },
			rgb = present.MAP_COLORS.ONEWAY_EDGE },
		{ class = "bhp-key-oneway-in", size = { 24, present.ONEWAY_WIDTH }, rgb = present.MAP_COLORS.ONEWAY,
			margin = { present.ONEWAY_EDGE_W, 0, present.ONEWAY_EDGE_W, 0 } },
	}
end

-- rgb times f (each channel, alpha not part of it): a colour as dark as f
-- of it, with its hue.
function present.dim(rgb, f)
	return { rgb[1] * f, rgb[2] * f, rgb[3] * f }
end

-- The relative luminance of rgb (0..1, sRGB; WCAG's): how bright a colour
-- looks, the measure of spec 11.10.
function present.luminance(rgb)
	local function lin(c) return c <= 0.03928 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4 end
	return 0.2126 * lin(rgb[1]) + 0.7152 * lin(rgb[2]) + 0.0722 * lin(rgb[3])
end

------------------------------------------------------------------------
-- the current group's line, blinking (spike, 2026-11-30)
------------------------------------------------------------------------

-- In steps o-- / -o- / --o: the current group's line cut into short
-- pieces along its way, the pieces in sets 1, 2, 3, 1, 2, 3 ... (set 1 at
-- the line's start), each set a Chart of its own (ui.lua) whose alpha goes
-- up and down by a CSS animation (alphaScale, as base's popups fade in),
-- the sets' bright moments 0, 1/n, 2/n ... of the period apart: the bright
-- part runs along the line. "blink" is the agreed fallback: one
-- layer, the whole line up and down. "off" draws the line as before.
-- base's style sheets have no animation delay, and a StyleSheet made in
-- Lua (styleutil.makeStyle) holds no animation (gui.d.tl StyleSheet: only
-- colours, size, padding, font size, images): each set's own keyframes,
-- one fixed CSS class per period, alphas, set count and set, from the lists
-- below (bhp.css.lua makes them all). The e2e's flow command picks one of
-- them, and the piece length (worked out in Lua) takes any value.
present.FLOW = {
	MODES = { "flow", "blink", "off" },
	PERIODS = { 0.6, 0.8, 1.0, 1.2, 1.5, 2.0, 2.5, 3.0 }, -- seconds
	LOWS = { 0.0, 0.2, 0.4, 0.6 },                         -- alphaScale at the dark moment
	HIGHS = { 0.8, 1.0 },                                  -- and at the bright one
	GROUPS = { 2, 3, 4 },                                  -- sets of "flow" ("blink" is 1)
	MIN_LENGTH = 4, MAX_LENGTH = 80,                       -- piece length, map pixels
	-- the layers' solid line, map pixels (a thicker line):
	-- a thin see-through leg is drawn width * FAINT_RATIO, as its 2 is half the
	-- solid 4 when off
	MIN_WIDTH = 2, MAX_WIDTH = 10,
	FAINT_RATIO = 0.5,
	-- the bright moment's shape (a moving 1, 0.5, 0): tri
	-- up and down in straight lines (as before), tail up in a
	-- straight line and down in one twice as long, so along the way the
	-- sets read "... 0.5, 1, 0 ..." (n = 3): the bright part trails a tail.
	-- The tail's first form rose at once (in 0.01 of the period) and the
	-- move looked abrupt: it fades in now. "blink" (one set) is tri
	-- always
	SHAPES = { "tri", "tail" },
	-- tail's rise takes 1 / max(n, TAIL_SETS) of the period and its fall
	-- twice that: n = 3 rises in 1/3 and falls in 2/3, the whole period;
	-- n = 4 in 1/4 and 1/2, so at each bright moment the sets still read
	-- 0, 0.5, 1, 0 along the way (the tail two sets long, the one ahead
	-- dark), as n = 3; n = 2 has no room for 1/2 and 1 and takes n = 3's
	TAIL_SETS = 3,
}
-- the values the window starts with (not saved: a try-out). low 0: 0.4
-- was hard to see in the game, 0 somewhat better; width 6 (the solid
-- line off is 4); shape tail in 4 sets: shown tail in 3 sets, then 4, at
-- 1.5 s in the game, it was chosen (seen in play, 2026-12-12). tri stays
-- for the e2e's flow command
present.FLOW_DEFAULT = { mode = "flow", period = 1.5, high = 1.0, low = 0.0, length = 12, groups = 4, width = 6,
	shape = "tail" }

-- The widths of the layers' lines for settings f: { solid, faint } (map
-- pixels), from f.width (FLOW_DEFAULT's when it is missing).
function present.flowWidths(f)
	local w = type(f) == "table" and type(f.width) == "number" and f.width or present.FLOW_DEFAULT.width
	return { solid = w, faint = w * present.FLOW.FAINT_RATIO }
end

local function round(v) return math.floor(v + 0.5) end

-- The animation's and the CSS class's name of set i (1..n) of n; shape
-- tail adds "-tail" (tri's names as before). Here and in flowKeyframes a
-- nil shape is tri: the window's default shape is filled in by flowLayers
-- alone, so pass the shape flowLayers gave, not a setting's own.
function present.flowName(period, low, high, n, i, shape)
	return string.format("bhp-flow-p%d-l%d-h%d-n%d-i%d", round(period * 10), round(low * 100), round(high * 100), n, i)
		.. (shape == "tail" and "-tail" or "")
end

-- alphaScale of set i of n at t (0..1 of the period): high at (i - 1) / n,
-- down to low in a straight line w / 2 before and after it, low the rest
-- of the period. w = 2 / n (at most 1): set i is low again just when the
-- next one is bright, so one set at a time is bright ("o-- / -o- / --o")
-- and the bright part moves on smoothly; n = 1 (blink) and n = 2 go up and
-- down all the period.
function present.flowAlpha(n, i, low, high, t)
	local c = (i - 1) / n
	local half = math.min(1, 2 / n) / 2
	local d = math.abs(t - c) % 1
	d = math.min(d, 1 - d)
	return low + (high - low) * math.max(0, 1 - d / half)
end

-- Shape tail's rise and fall for n sets (parts of the period; FLOW.TAIL_SETS).
function present.flowTailSpan(n)
	local rise = 1 / math.max(n, present.FLOW.TAIL_SETS)
	return rise, 2 * rise
end

-- Shape tail's alphaScale of set i of n at t: high at (i - 1) / n, down
-- in a straight line to low fall later, low then, and up in a straight
-- line from low to high in the rise before the next bright moment
-- (flowTailSpan). n = 3: 1, 0.5, 0 at the bright moment and 1/3, 2/3 of
-- the period after it, back up by the next.
function present.flowTailAlpha(n, i, low, high, t)
	local c = (i - 1) / n
	local rise, fall = present.flowTailSpan(n)
	local d = (t - c) % 1
	if d <= fall then return low + (high - low) * (1 - d / fall) end
	if d >= 1 - rise then return low + (high - low) * (d - (1 - rise)) / rise end
	return low
end

-- The keyframes of set i of n: { [t] = { alphaScale = a } } at 0, 1 and
-- where the straight lines meet (tri: the peak, its two feet; tail: the
-- peak, the foot of the fall, the foot of the rise), so the engine's
-- interpolation between them is flowAlpha (flowTailAlpha) itself.
function present.flowKeyframes(n, i, low, high, shape)
	local c = (i - 1) / n
	local alpha, points = present.flowAlpha, nil
	if shape == "tail" then
		local rise, fall = present.flowTailSpan(n)
		alpha = present.flowTailAlpha
		points = { 0, 1, c, (c + fall) % 1, (c - rise) % 1 }
	else
		local half = math.min(1, 2 / n) / 2
		points = { 0, 1, c, (c + half) % 1, (c - half) % 1 }
	end
	local out = {}
	for _, t in ipairs(points) do
		local a = round(alpha(n, i, low, high, t) * 1e6) / 1e6
		-- 0.999999... and 1 are one key (the same alpha as 0)
		out[round(t * 1e6) / 1e6] = { alphaScale = a }
	end
	return out
end

local function member(list, v)
	for _, x in ipairs(list) do
		if x == v then return true end
	end
	return false
end

-- Every animation bhp.css.lua makes: { { name, period, keyframes } }; a
-- low not below the high is left out.
function present.flowAnimations()
	local F, out = present.FLOW, {}
	for _, period in ipairs(F.PERIODS) do
		for _, low in ipairs(F.LOWS) do
			for _, high in ipairs(F.HIGHS) do
				if low < high then
					local sets = { 1 }
					for _, n in ipairs(F.GROUPS) do sets[#sets + 1] = n end
					for _, n in ipairs(sets) do
						for i = 1, n do
							out[#out + 1] = { name = present.flowName(period, low, high, n, i), period = period,
								keyframes = present.flowKeyframes(n, i, low, high) }
						end
					end
					-- tail: the flow's sets only (blink is tri)
					for _, n in ipairs(F.GROUPS) do
						for i = 1, n do
							out[#out + 1] = { name = present.flowName(period, low, high, n, i, "tail"), period = period,
								keyframes = present.flowKeyframes(n, i, low, high, "tail") }
						end
					end
				end
			end
		end
	end
	return out
end

-- The layers to draw for settings f: { n = sets, classes = { class of set
-- 1..n } }, or nil when the line is drawn as before (off, or a value not
-- in the lists, so no class of it exists).
function present.flowLayers(f)
	if type(f) ~= "table" or (f.mode ~= "flow" and f.mode ~= "blink") then return nil end
	local F = present.FLOW
	if not (member(F.PERIODS, f.period) and member(F.LOWS, f.low) and member(F.HIGHS, f.high) and f.low < f.high) then
		return nil
	end
	local n, shape = 1, "tri"
	if f.mode == "flow" then
		if not member(F.GROUPS, f.groups) then return nil end
		n = f.groups
		-- no shape given: the window's (FLOW_DEFAULT's), as flowWidths does
		shape = f.shape == nil and present.FLOW_DEFAULT.shape or f.shape
		if not member(F.SHAPES, shape) then return nil end
	end
	local classes = {}
	for i = 1, n do classes[i] = present.flowName(f.period, f.low, f.high, n, i, shape) end
	return { n = n, classes = classes, shape = shape }
end

------------------------------------------------------------------------
-- the stops' ranges as see-through discs (spec 11.5; a try-out from
-- 2026-11-30 made the way)
------------------------------------------------------------------------

-- The coverage circles filled, then (2026-12-01, spec 11.5) with no
-- edge line, a see-through disc being enough: the range is a see-through disc
-- with no edge, no circle line. A Chart series cannot fill a circle
-- (builtin.d.tl SeriesParam: gradientFill fills under a line down to the
-- axis), so each range gets a component of its own on the map's
-- FloatingLayout (as the stops' marks, so its middle meets theirs:
-- BHP-31), its ground BHP's own white disc (icons/bhp_fill_disc.tga, made by
-- tools/make_fill_disc.py: base's marker.tga blurred and left a square's
-- trace at the corners when stretched), its disc as wide as the range (its
-- frame a little wider, present.fillFrame). The fill command (a try-out,
-- e2e_proto) can still change how:
--   "class": a fixed CSS class per size (bhp.css.lua makes them all from
--     present.fillSizes), the frame's width rounded to the nearest: the
--     way the game was seen to draw it (BHP-31), the default
--   "style": each component's own StyleSheet (size, minSize, maxSize, as
--     base's layer legend sizes its swatches, layer_terrain.tl) [推測:
--     whether a StyleSheet's size works on a FloatingLayout's child]
--   "off": no disc at all (the hovered stop's neither)
-- The alpha is a class too, in both modes (bhp.css.lua: the colour at each
-- alpha below). order: the discs under the map's Chart (the buildings'
-- dots and the streets on it, so no dot's colour is tinted blue) or over
-- it (under the stops' marks either way). overflow: the
-- FloatingLayoutChild's overflowMode (builtin.d.tl: Overflow "allow
-- leaving the parent rect"), none = not given (base's default).
present.FILL = {
	MODES = { "off", "style", "class" },
	-- (0.22: the hovered stop's of the first draft of spec 11.26 item 1, kept for
	-- the e2e's fill alpha; 0.3 the hovered stop's since, to tell it from
	-- the discs it overlaps)
	ALPHAS = { 0.05, 0.1, 0.15, 0.2, 0.22, 0.3, 0.4, 0.5, 0.7 },
	ORDERS = { "under", "over" },
	OVERFLOWS = { "none", "overflow", "keepinside" },
	-- the size classes, pixels: MIN, MIN + STEP, ... MAX (131 classes). 2
	-- apart, so the frame drawn is within 1 px of the one wanted (8 apart
	-- drew a circle of 137 px at 136, BHP-31). MAX_SIZE is also the
	-- widest frame placed at all: past it the map places no disc (ui.lua,
	-- judged by the RADIUS disc's frame so all discs go and come back at
	-- one zoom). Frames of 122 to 268 px drew round, 348 and 438 px were
	-- squeezed sideways into ellipses off their marks [計測; between 268
	-- and 348 is not measured, the cause not known yet,
	-- BHP-33], so 268, the widest measured right
	MIN_SIZE = 8, MAX_SIZE = 268, STEP = 2,
	-- the e2e's fill force = true (BHP-33, to measure why wider frames drew
	-- as ellipses): the discs go past MAX_SIZE, still by class (the
	-- ellipses were seen by class), so classes from MAX_SIZE + STEP to
	-- FORCE_MAX_SIZE are made too; play never uses them. 518, not 520: a
	-- frame as high as the map (520) has no room to be placed by
	-- (geometry.fillBox gives v = 0, its middle at the map's, off its mark)
	FORCE_MAX_SIZE = 518,
	-- the disc picture (icons/bhp_fill_disc.tga, tools/make_fill_disc.py):
	-- DISC_PX square, its disc (the 50 % alpha edge) DISC_D across. The
	-- picture fills the component, so the disc is DISC_D / DISC_PX of the
	-- frame: the frame is the range's width x DISC_PX / DISC_D (fillFrame),
	-- or the disc's edge falls inside the range (BHP-31: about 4 frame px
	-- short on a circle of 200). The picture's test measures DISC_D.
	DISC_PX = 256, DISC_D = 250,
	-- white (spec 11.26 item 1): the blue of the range line
	-- the discs took the place of (11.5) tinted the shops' blue dots and was
	-- the blue of a chosen button
	RGB = { 1, 1, 1 },
	-- the alpha of the stop under the mouse's disc: darker than the
	-- others' (fill.alpha, 0.1) [spec 11.26 item 1; was 0.4
	-- on the blue]. 0.3, not the first 0.22: with the toggle on, the
	-- hovered disc was hard to tell from the 0.10 ones it overlaps
	HOVER_ALPHA = 0.3,
	-- the widest catchment area a stop has: a bus station's 175 m, the
	-- base game's road station entrance [計測 2026-12-01, spec 11.5 追記: St
	-- Mary Cray 77168]; its frame decides whether the discs are placed
	-- (MAX_SIZE), and geometry.discZoom stops the zoom (and opens a town)
	-- within it
	RADIUS = 175,
}
-- the values the window starts with (not saved): the discs by size class,
-- under the map's Chart, white at 10 % [spec 11.26 item 1;
-- 20 % of the blue before]
-- The e2e's switches to find BHP-33's cause (fill force, chart, only,
-- image, measure) are off: the map as play draws it
present.FILL_DEFAULT = { mode = "class", alpha = 0.1, order = "under", overflow = "none", force = false, chart = true,
	image = true, measure = false, only = nil }

-- The width of the frame (the component) whose disc is d pixels across
-- (the range's width): d x DISC_PX / DISC_D. nil for a d that is no
-- finite number.
function present.fillFrame(d)
	d = present.num(d)
	if not d then return nil end
	local F = present.FILL
	return d * F.DISC_PX / F.DISC_D
end

-- Every size class's width in pixels, smallest first: 2 apart from
-- MIN_SIZE to MAX_SIZE.
function present.fillSizes()
	local F, out = present.FILL, {}
	for s = F.MIN_SIZE, F.MAX_SIZE, F.STEP do out[#out + 1] = s end
	return out
end

-- The e2e's extra size classes (fill force, BHP-33): 2 apart from
-- MAX_SIZE + STEP to FORCE_MAX_SIZE.
function present.fillForceSizes()
	local F, out = present.FILL, {}
	for s = F.MAX_SIZE + F.STEP, F.FORCE_MAX_SIZE, F.STEP do out[#out + 1] = s end
	return out
end

-- The size class nearest a frame d pixels wide (present.fillFrame of the
-- range's width): its width, and whether d lay past the classes (clamped:
-- the drawn disc is smaller or larger than the range). A half step rounds
-- up. force: the e2e's extra classes too (up to FORCE_MAX_SIZE). nil for
-- a d that is no finite number.
function present.fillClassSize(d, force)
	d = present.num(d)
	if not d then return nil end
	local F = present.FILL
	local max = force and F.FORCE_MAX_SIZE or F.MAX_SIZE
	local s = math.floor(d / F.STEP + 0.5) * F.STEP
	if s < F.MIN_SIZE then return F.MIN_SIZE, true end
	if s > max then return max, true end
	return s, false
end

-- The CSS classes of a size and of an alpha.
function present.fillSizeClass(s) return string.format("bhp-fill-s%d", s) end
function present.fillAlphaClass(a) return string.format("bhp-fill-a%d", round(a * 100)) end

------------------------------------------------------------------------
-- the stops' number badges (spec 3.3, 3.6, 11.24)
------------------------------------------------------------------------

-- base's number badge of the line editor's map (manager_hud_util.tl
-- stopNumberButton): SIZE square px on the map and in the stop list (base's
-- 24 is big on BHP's map; 20 = the current group's mark and the list's
-- number column, section.NUM: a trial value, to be set by eye). The hub's
-- row's H is on base's waypoint ground, NeutralMedium half clear.
present.BADGE = { SIZE = 20, NEUTRAL = { 0.502, 0.502, 0.502 }, NEUTRAL_ALPHA = 0.5 }

-- The numbers the map's stops are drawn with: list { group, ids, nums },
-- the current group's stop list (spec 11.45; its list open or not), ids as
-- the list shows them (model.orderIds), nums: stop id -> its row's number
-- (model.listNumbers: the game's 3D numbers, spec 11.29 1; a stop without
-- one, or no nums: its place in the list). Returns stop id -> { n, group }.
-- One number a stop, its first row's. hubId (the hub's own stop) gets none:
-- its marks stay.
function present.stopNumbers(list, hubId)
	local out = {}
	if type(list) ~= "table" then return out end
	for i, id in ipairs(type(list.ids) == "table" and list.ids or {}) do
		if id ~= hubId and not out[id] then
			out[id] = { n = type(list.nums) == "table" and list.nums[id] or i, group = list.group }
		end
	end
	return out
end

-- The numbers as one text (what the map's lines are worked out with, ui.lua
-- linesKey: a stop's rectangles go while it has a number), sorted.
function present.stopNumbersKey(numbers)
	local keys = {}
	for id, e in pairs(type(numbers) == "table" and numbers or {}) do
		keys[#keys + 1] = tostring(id) .. "=" .. tostring(e.group) .. ":" .. tostring(e.n)
	end
	table.sort(keys)
	return table.concat(keys, ",")
end

-- The text colour on a badge of ground rgb: "dark" on a light ground,
-- "light" on a dark one, as base chooses it (gui_react_util.tl:434
-- foregroundColorClassForColor: the mean of the three channels over 0.5).
-- Worked out here, as whether a mod may call base's is not on record.
function present.badgeInk(rgb)
	if type(rgb) ~= "table" then return "light" end
	local r, g, b = tonumber(rgb[1]) or 0, tonumber(rgb[2]) or 0, tonumber(rgb[3]) or 0
	return (r + g + b) / 3 > 0.5 and "dark" or "light"
end

return present
