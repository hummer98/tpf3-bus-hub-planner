-- Bus Hub Planner: the minimap's view and drawing helpers (pure Lua).
--
-- The map is a panel of geometry.WIDTH x geometry.HEIGHT pixels (the base
-- size in bhp.css.lua; larger when the window is, geometry.setSize). A
-- view is { cx, cy, h, zoom }: the world point in the middle and the world
-- height shown at zoom 1. World y grows to the north, screen y downwards,
-- so north is up on the map.
--
-- Lines are drawn as the series of a Chart (its axes go from 0 to 1) and
-- markers as children of a FloatingLayout placed by h/v fractions, the way
-- Gegenlinien Reverse Lines draws its route map: a FloatingLayout child of
-- size s at fraction h sits at h * (WIDTH - s) pixels. The Chart draws its
-- axis range a little inside its box (geometry.chartInsets): with its font
-- at 1 (bhp.css.lua, BHP-31) 8 screen px stay free on the left, 2 on the
-- right and about 4 at the top. ui.lua narrows the axis range inside 0..1 by those gaps
-- (geometry.chartAxes), so the data's 0..1 spans the whole box as the marks
-- do.
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"

local geometry = {}

-- The map's size as it opens (bhp.css.lua's base classes, the window's
-- least size); WIDTH and HEIGHT are the size it is drawn at now: the
-- window follows its edges (section.resizeLayout, ui.lua), and every
-- function here reads them at the call, so the whole map follows
-- geometry.setSize. One planner window at a time, so one size.
geometry.BASE_WIDTH, geometry.BASE_HEIGHT = 640, 520
geometry.WIDTH, geometry.HEIGHT = geometry.BASE_WIDTH, geometry.BASE_HEIGHT
-- MAX_ZOOM is the zoom's limit only while the e2e's fill force is on (to
-- measure BHP-33's wide discs); in play the limit is the town's discZoom
-- (geometry.zoom), so the range discs never pass their measured size
geometry.MIN_ZOOM, geometry.MAX_ZOOM = 0.5, 8
-- On the map, in pixels at UI scale 1 (ui.lua places them, bhp.css.lua
-- sizes them): the hub's yellow "HUB" tag {w, h} and the font of its text,
-- the hub's name under it {w, h}, a stop as the hub (square).
-- 36 holds "HUB" at 11 px with room (an upper-case letter at font 10 is
-- about 6 screen px = 4 px at UI scale 1 wide on bhp5b.png, BHP-5).
geometry.HUB_TAG, geometry.HUB_FONT = { 36, 20 }, 11
-- the hovered stop's label (spec 11.26 2, 3b; the hub's name went into
-- it): its height in px, its width from section.labelWidth. 20 for its
-- line (12 px bold and the 12 px person icon), and its ground's padding 4
-- and edge 1 above and below (section.LABEL_PAD_V, LABEL_BORDER)
geometry.LABEL_H = 20 + 2 * (4 + 1)
geometry.HUB_STOP = 22
-- a train station's mark (a display, no hub to choose): the station icon
-- (its own size 24) shrunk to 16, smaller than a terminal's square (18);
-- the kit has no station icon of its own size 16 or 18
geometry.RAIL_MARK = 16

local function clamp(v, a, b) return math.max(a, math.min(b, v)) end

-- The map's size now (UI px, whole numbers): w x h, or the base size for
-- anything that is no positive number. Returns whether it changed.
function geometry.setSize(w, h)
	if type(w) ~= "number" or type(h) ~= "number" or not (w > 0) or not (h > 0) or w ~= w or h ~= h
		or w == math.huge or h == math.huge then
		w, h = geometry.BASE_WIDTH, geometry.BASE_HEIGHT
	end
	w, h = math.floor(w + 0.5), math.floor(h + 0.5)
	local changed = w ~= geometry.WIDTH or h ~= geometry.HEIGHT
	geometry.WIDTH, geometry.HEIGHT = w, h
	return changed
end

-- View v for a map that goes from oldH to newH pixels high: the same
-- metres per pixel (geometry.scale) about the same middle, so a larger
-- map shows more around it and a smaller one less; the zoom and its
-- limits (geometry.discZoom: h over HEIGHT) stay. A copy; v itself for no
-- usable heights.
function geometry.resizeView(v, oldH, newH)
	if type(v) ~= "table" or type(v.h) ~= "number" or type(oldH) ~= "number" or type(newH) ~= "number"
		or not (oldH > 0) or not (newH > 0) then
		return v
	end
	return { cx = v.cx, cy = v.cy, h = v.h * newH / oldH, zoom = v.zoom }
end

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- The highest zoom for a view h metres high at zoom 1 at which the widest
-- range disc (present.FILL.RADIUS, a bus station's 175 m) has a frame (its
-- width x DISC_PX / DISC_D, present.fillFrame) within present.FILL.MAX_SIZE
-- px, the widest frame measured to draw right (BHP-33: wider ones came out
-- as ellipses off their marks, the cause not known). It is the zoom's upper
-- limit (geometry.zoom: the + button, the wheel, the e2e's zoom) and caps
-- the view a town opens at (geometry.fit, also the whole town button), so
-- the discs show at every zoom the player can reach (a limit of 1.4
-- times is fine); ui.lua still places no disc past it, for a view below
-- it that MIN_ZOOM holds (below). Within MIN_ZOOM..MAX_ZOOM:
-- a view less than about 348 m high (geometry.fit's least is 220 m) would
-- want less than MIN_ZOOM, and the lower limit wins: such a small town
-- opens at MIN_ZOOM without its discs, as the plan put the lower limit
-- first (BHP-33).
-- MAX_ZOOM for an h that is no positive number.
function geometry.discZoom(h)
	if not finite(h) or h <= 0 then return geometry.MAX_ZOOM end
	local F = present.FILL
	local cap = F.MAX_SIZE * F.DISC_D / F.DISC_PX * h / (2 * F.RADIUS * geometry.HEIGHT)
	return clamp(cap, geometry.MIN_ZOOM, geometry.MAX_ZOOM)
end

-- A view that shows all points with a margin.
function geometry.fit(points, margin)
	local minx, maxx, miny, maxy = math.huge, -math.huge, math.huge, -math.huge
	for _, p in ipairs(type(points) == "table" and points or {}) do
		if type(p) == "table" and finite(p.x) and finite(p.y) then
			minx, maxx = math.min(minx, p.x), math.max(maxx, p.x)
			miny, maxy = math.min(miny, p.y), math.max(maxy, p.y)
		end
	end
	if minx == math.huge then minx, maxx, miny, maxy = -500, 500, -500, 500 end
	local aspect = geometry.WIDTH / geometry.HEIGHT
	local h = math.max(maxy - miny, (maxx - minx) / aspect, 200) * (margin or 1.1)
	-- zoom 1 shows the whole town; a small town opens a little farther, so
	-- its range discs are placed (geometry.discZoom)
	return { cx = (minx + maxx) / 2, cy = (miny + maxy) / 2, h = h, zoom = math.min(1, geometry.discZoom(h)) }
end

function geometry.bounds(v)
	local h = v.h / v.zoom
	local w = h * geometry.WIDTH / geometry.HEIGHT
	return { minx = v.cx - w / 2, maxx = v.cx + w / 2, miny = v.cy - h / 2, maxy = v.cy + h / 2 }
end

-- metres per pixel
function geometry.scale(v)
	return v.h / v.zoom / geometry.HEIGHT
end

-- world -> pixels in the panel
function geometry.project(v, x, y)
	local b = geometry.bounds(v)
	return (x - b.minx) / (b.maxx - b.minx) * geometry.WIDTH,
		(b.maxy - y) / (b.maxy - b.miny) * geometry.HEIGHT
end

-- pixels in the panel -> world
function geometry.unproject(v, px, py)
	local b = geometry.bounds(v)
	return b.minx + px / geometry.WIDTH * (b.maxx - b.minx),
		b.maxy - py / geometry.HEIGHT * (b.maxy - b.miny)
end

-- world -> the Chart's 0..1 axes (y up)
function geometry.chartPoint(v, x, y)
	local px, py = geometry.project(v, x, y)
	return px / geometry.WIDTH, 1 - py / geometry.HEIGHT
end

-- Zoom by factor, keeping the point at (u, t) (fractions of the panel,
-- 0.5/0.5 = the middle) where it is, within MIN_ZOOM..max. max defaults to
-- the town's discZoom (BHP-33), so a caller that forgets it cannot zoom
-- the discs past their measured size; only the e2e's fill force gives
-- MAX_ZOOM (controls.maxZoom). A view above max (force just turned off)
-- comes down to it.
function geometry.zoom(v, factor, u, t, max)
	u, t = u or 0.5, t or 0.5
	max = math.max(geometry.MIN_ZOOM, max or geometry.discZoom(v.h))
	local wx, wy = geometry.unproject(v, u * geometry.WIDTH, t * geometry.HEIGHT)
	local n = { cx = v.cx, cy = v.cy, h = v.h, zoom = clamp(v.zoom * factor, geometry.MIN_ZOOM, max) }
	local b = geometry.bounds(n)
	n.cx = wx - (u - 0.5) * (b.maxx - b.minx)
	n.cy = wy + (t - 0.5) * (b.maxy - b.miny)
	return n
end

-- Drag by (dx, dy) pixels: the map follows the mouse.
function geometry.pan(v, dx, dy)
	local s = geometry.scale(v)
	return { cx = v.cx - dx * s, cy = v.cy + dy * s, h = v.h, zoom = v.zoom }
end

function geometry.centerOn(v, x, y)
	return { cx = x, cy = y, h = v.h, zoom = v.zoom }
end

-- The h/v fractions of a FloatingLayout child of size s pixels (s wide and
-- sh high, sh defaults to s) centred on the world point, or nil when it
-- would not be fully inside the panel.
function geometry.marker(v, x, y, s, sh)
	if not finite(x) or not finite(y) then return nil end
	sh = sh or s
	local px, py = geometry.project(v, x, y)
	local rx, ry = s / 2, sh / 2
	if px < rx or py < ry or px > geometry.WIDTH - rx or py > geometry.HEIGHT - ry then return nil end
	return { h = (px - rx) / (geometry.WIDTH - s), v = (py - ry) / (geometry.HEIGHT - sh), px = px, py = py }
end

-- A label w x lh px centred at the map point (x, y), as marker places a
-- mark, but kept inside the map instead of left out where it would cross
-- an edge: the hovered stop's name and people (spec 11.26 2, 3b) are
-- wider than a mark and placed above the stop's range, and a stop near
-- the map's edge still shows them. at: the map point that must be on the
-- map for the label to be placed (the stop's mark), nil: (x, y). nil when
-- that point is off the map or the label is wider or higher than it.
-- { h, v, px, py (the point), lx, ly (the label's middle, px) }.
-- dy: map px added to the point's py before the label is kept inside (up
-- is less; geometry.labelAbove), nil 0.
function geometry.labelBox(v, x, y, w, lh, atX, atY, dy)
	if not finite(x) or not finite(y) or not finite(w) or not finite(lh) then return nil end
	if dy ~= nil and not finite(dy) then return nil end
	local W, H = geometry.WIDTH, geometry.HEIGHT
	if w <= 0 or lh <= 0 or w >= W or lh >= H then return nil end
	local ax, ay = x, y
	if atX ~= nil or atY ~= nil then
		if not finite(atX) or not finite(atY) then return nil end
		ax, ay = atX, atY
	end
	local qx, qy = geometry.project(v, ax, ay)
	if qx < 0 or qy < 0 or qx > W or qy > H then return nil end
	local px, py = geometry.project(v, x, y)
	local lx = math.max(w / 2, math.min(W - w / 2, px))
	local ly = math.max(lh / 2, math.min(H - lh / 2, py + (dy or 0)))
	return { h = (lx - w / 2) / (W - w), v = (ly - lh / 2) / (H - lh), px = px, py = py, lx = lx, ly = ly }
end

-- A box w x h (map px) with its left top at (left, top), kept inside the map:
-- { h, v (a FloatingLayoutChild's), left, top }; nil for one as large as it.
function geometry.boxAt(left, top, w, h)
	local W, H = geometry.WIDTH, geometry.HEIGHT
	if not (finite(left) and finite(top) and finite(w) and finite(h)) or w >= W or h >= H then return nil end
	left, top = math.max(0, math.min(W - w, left)), math.max(0, math.min(H - h, top))
	return { h = left / (W - w), v = top / (H - h), left = left, top = top }
end

-- The hovered stop's label right over its mark (an e2e: placed over the
-- range disc's top edge it was some 95 px off its stop and read as
-- another stop's name): centred on the mark (x, y)
-- across, its bottom LABEL_LIFT px
-- above the top of what the stop shows (top: map px from the mark's middle
-- up, its mark's half height or its rectangles' reach up). Kept inside the
-- map as labelBox keeps it; nil when the mark is off the map.
-- down: map px from the mark's middle down to its bottom (its half
-- height). Given, a label that does not fit over the mark (it would be
-- pushed down onto the mark at the map's top edge) goes under it instead:
-- its top LABEL_LIFT px under the mark's bottom (kept down on the mark
-- it hid the stop). The box then has below = true.
geometry.LABEL_LIFT = 2
function geometry.labelAbove(v, x, y, w, lh, top, down)
	if not finite(lh) then return nil end
	local t = finite(top) and math.max(top, 0) or 0
	local box = geometry.labelBox(v, x, y, w, lh, x, y, -(t + geometry.LABEL_LIFT + lh / 2))
	if box and finite(down) and box.py - t - geometry.LABEL_LIFT - lh < 0 then
		local d = math.max(down, 0)
		local under = geometry.labelBox(v, x, y, w, lh, x, y, d + geometry.LABEL_LIFT + lh / 2)
		if under then
			under.below = true
			return under
		end
	end
	return box
end

-- How far a stop's rectangles (model.stopRectsOf: { x0, y0, x1, y1 (its
-- ends, world), widthPx, border }) reach from the map point (x, y), its
-- mark, in map px: right (the furthest corner to the right of it) and up
-- (the furthest above it), 0 for none or a part not whole.
function geometry.rectsReach(v, x, y, rects)
	if not finite(x) or not finite(y) then return 0, 0 end
	local px, py = geometry.project(v, x, y)
	local right, up = 0, 0
	for _, r in ipairs(type(rects) == "table" and rects or {}) do
		if type(r) == "table" and finite(r.x0) and finite(r.y0) and finite(r.x1) and finite(r.y1) then
			local ax, ay = geometry.project(v, r.x0, r.y0)
			local bx, by = geometry.project(v, r.x1, r.y1)
			local dx, dy = bx - ax, by - ay
			local L = math.sqrt(dx * dx + dy * dy)
			local hw = (finite(r.widthPx) and r.widthPx or 0) / 2 + (finite(r.border) and r.border or 0)
			local nx, ny = 0, 0
			if L > 0 then nx, ny = -dy / L * hw, dx / L * hw end
			for _, c in ipairs({ { ax + nx, ay + ny }, { ax - nx, ay - ny }, { bx + nx, by + ny }, { bx - nx, by - ny } }) do
				if c[1] - px > right then right = c[1] - px end
				if py - c[2] > up then up = py - c[2] end
			end
		end
	end
	return right, up
end

------------------------------------------------------------------------
-- the calibration (the e2e's calib and maprect commands): the map's lines
-- (the Chart) and its marks (the FloatingLayout's children) were seen
-- apart on the screen (the discs looked stretched into
-- ellipses). These draw both at the same points and turn what the
-- game measures into numbers, to find which of the two moves (nothing here
-- is a fix).
------------------------------------------------------------------------

-- the mark's side and a cross's arm (each way) in map pixels, how far the
-- corner points keep from the edges (a mark must be fully inside to be
-- placed, geometry.marker), and the crosses' line width
geometry.CALIB_MARK, geometry.CALIB_ARM, geometry.CALIB_INSET, geometry.CALIB_LINE = 8, 12, 24, 2

-- The five points, each { name, px, py (map pixels from the top left), u,
-- t (the Chart's 0..1, t up), h, v (a FloatingLayout child of size
-- CALIB_MARK centred there, as geometry.marker places one), arm = { {xs,
-- ys} horizontal, {xs, ys} vertical } (the cross in the Chart's units) }.
function geometry.calibPoints()
	local W, H, M, s, a = geometry.WIDTH, geometry.HEIGHT, geometry.CALIB_INSET, geometry.CALIB_MARK, geometry.CALIB_ARM
	local spots = { { "topLeft", M, M }, { "topRight", W - M, M }, { "bottomLeft", M, H - M },
		{ "bottomRight", W - M, H - M }, { "middle", W / 2, H / 2 } }
	local out = {}
	for i, sp in ipairs(spots) do
		local px, py = sp[2], sp[3]
		local u, t = px / W, 1 - py / H
		out[i] = { name = sp[1], px = px, py = py, u = u, t = t,
			h = (px - s / 2) / (W - s), v = (py - s / 2) / (H - s),
			arm = { { xs = { (px - a) / W, (px + a) / W }, ys = { t, t } },
				{ xs = { u, u }, ys = { 1 - (py - a) / H, 1 - (py + a) / H } } } }
	end
	return out
end

local function num(v) return finite(v) and v or nil end

-- A rectangle from a widget's top left (x0, y0) and bottom right (x1, y1),
-- as the game's node ref gives them (getPosition(0, 0) and (1, 1)):
-- { x0, y0, x1, y1, w, h, cx, cy }, nil when a corner is missing.
function geometry.rect(x0, y0, x1, y1)
	x0, y0, x1, y1 = num(x0), num(y0), num(x1), num(y1)
	if not (x0 and y0 and x1 and y1) then return nil end
	return { x0 = x0, y0 = y0, x1 = x1, y1 = y1, w = x1 - x0, h = y1 - y0, cx = (x0 + x1) / 2, cy = (y0 + y1) / 2 }
end

-- Whether the rectangles' numbers look like fractions of the screen (all
-- corners within -0.5..1.5) rather than pixels: base's own code compares
-- getPosition's x with 0.5 (content_card.tl:186, menu_icon_react_util.tl:
-- 210) [ソース], but no measure says which yet [推測]. "none" without a rect.
function geometry.rectUnit(rects)
	local any = false
	for _, r in pairs(rects) do
		if type(r) == "table" and r.x0 then
			any = true
			for _, k in ipairs({ "x0", "y0", "x1", "y1" }) do
				if r[k] < -0.5 or r[k] > 1.5 then return "px" end
			end
		end
	end
	return any and "fraction" or "none"
end

-- The rectangle in screen pixels: as it is (unit "px"), or times the
-- viewport { w, h } (unit "fraction"); nil without what it needs.
function geometry.rectPx(r, unit, viewport)
	if type(r) ~= "table" or not r.x0 then return nil end
	if unit == "px" then return geometry.rect(r.x0, r.y0, r.x1, r.y1) end
	if unit ~= "fraction" or type(viewport) ~= "table" or not num(viewport.w) or not num(viewport.h) then return nil end
	return geometry.rect(r.x0 * viewport.w, r.y0 * viewport.h, r.x1 * viewport.w, r.y1 * viewport.h)
end

-- The rectangle r (screen px) in UI px: each number over scale (screen px
-- per UI px); nil without a rectangle or a scale.
function geometry.rectUi(r, scale)
	if type(r) ~= "table" or not r.x0 or not num(scale) or scale <= 0 then return nil end
	return geometry.rect(r.x0 / scale, r.y0 / scale, r.x1 / scale, r.y1 / scale)
end

-- The point beside a rectangle over the screen's middle that is free of it
-- (spec 11.91 3), at the middle's height: BESIDE UI px past its edge on the
-- wider free side, half way to the screen's edge when that is off the screen.
-- Not the free side's middle: on a 16:9 screen that is under the town window.
-- rect: screen px, view: { w, h } the screen's, scale: screen px per UI px.
-- { x, y, side }, or nil and why: "clear" (the middle is not covered),
-- "narrow" (less than BESIDE_MIN free), "rect", "view", "scale" (not known).
geometry.BESIDE, geometry.BESIDE_MIN = 160, 100
function geometry.besideRect(rect, view, scale)
	if type(rect) ~= "table" or not (num(rect.x0) and num(rect.y0) and num(rect.x1) and num(rect.y1)) then return nil, "rect" end
	if type(view) ~= "table" or not num(view.w) or not num(view.h) then return nil, "view" end
	local cx, cy = view.w / 2, view.h / 2
	if cx < rect.x0 or cx > rect.x1 or cy < rect.y0 or cy > rect.y1 then return nil, "clear" end
	if not num(scale) or scale <= 0 then return nil, "scale" end
	local left, right = rect.x0, view.w - rect.x1
	local side = left > right and "left" or "right"
	local room = math.max(left, right)
	if room < geometry.BESIDE_MIN * scale then return nil, "narrow" end
	local off = geometry.BESIDE * scale
	if off >= room then off = room / 2 end
	return { x = side == "left" and rect.x0 - off or rect.x1 + off, y = cy, side = side }
end

-- Whether a section (card) lies within the list's scroll (list), both in
-- screen px, half a pixel of play: inScroll = all of it; topInScroll = its
-- top within the list and above its bottom edge (a section taller than
-- the list fits only so; a top on the bottom edge is out of sight, the
-- place a double click's new group was left in, BHP-40).
function geometry.cardInScroll(card, list)
	if type(card) ~= "table" or type(list) ~= "table" or not (num(card.y0) and num(card.y1) and num(list.y0) and num(list.y1)) then
		return nil, nil
	end
	local E = 0.5
	return card.y0 >= list.y0 - E and card.y1 <= list.y1 + E, card.y0 >= list.y0 - E and card.y0 < list.y1 - E
end

-- Whether a section taller than the list stopped short of the list's top
-- with room left to scroll (BHP-62: a group with its vehicle list
-- open, the stops list opened; one ensureVisible moved the list 96 px, the
-- room the list had before the open, and left the section's top 240 px
-- below the list's, with 733 px of room left [計測]).
-- card, list: screen px rects; room: the content's h less the list's;
-- scrolled: the list's top less the content's; slack: screen px of the
-- gap above the top that counts as at the top (ensureVisible leaves one:
-- the scrolled-to section's y0 was 20 px under the list's at 2 px a UI px
-- [計測 ui7 F09 call 3]; that it scales with the UI is [推測]). True or
-- false; nil when a value is not read.
function geometry.topShort(card, list, room, scrolled, slack)
	if type(card) ~= "table" or type(list) ~= "table" or not (num(card.y0) and num(list.y0)
		and num(room) and num(scrolled) and num(slack)) then
		return nil
	end
	return card.y0 - list.y0 > slack and room - scrolled > 0.5
end

-- What follows from the e2e's layoutrect rectangles (BHP-34,
-- BHP-32, BHP-35): r = { left, topbar, legend, bottombar, side, tabs, tab,
-- scroll, content, foot, head } in screen px (any may be missing), scale: screen px per UI px
-- (nil: no UI px). Each value is { px, ui } (ui nil without a scale), nil
-- when a rectangle it needs is missing:
--   sideBottom: the side's bottom less the left column's (+: the side ends
--     lower; BHP-34's band right of Undo / Redo is a negative one)
--   tabsBottom: the TabWidget's bottom less the left column's
--   tabTop: the shown tab's column's top below the TabWidget's (its tabs'
--     row and the content's padding)
--   headTop: the first heading's top below the tab's column's (0 when the
--     column has no spare height above its content)
--   footBottom: the TabWidget's bottom below the foot's (the content's
--     padding when nothing is spare)
--   footInTab: the tab's column's bottom below the foot's
--   scrollRoom: the list's content's height less the list's (how far it
--     can scroll; 0 or less: all of it shows, BHP-35)
--   scrolled: the list's top less its content's (how far it is scrolled)
--   rows: the bars over and under the map (spec 11.26 5a): top and
--     bottom (each one's height), legend (the legend in the bottom bar),
--     above (the left column's top to the top bar's bottom) and under (the
--     bottom bar's top to the left column's bottom)
function geometry.layoutGaps(r, scale)
	r = type(r) == "table" and r or {}
	local s = (num(scale) and scale > 0) and scale or nil
	local function both(v)
		if v == nil then return nil end
		return { px = v, ui = s and v / s or nil }
	end
	local function d(a, ka, b, kb)
		local ra, rb = r[a], r[b]
		if type(ra) ~= "table" or type(rb) ~= "table" or not num(ra[ka]) or not num(rb[kb]) then return nil end
		return ra[ka] - rb[kb]
	end
	local function h(k) return type(r[k]) == "table" and num(r[k].h) or nil end
	return {
		sideBottom = both(d("side", "y1", "left", "y1")),
		tabsBottom = both(d("tabs", "y1", "left", "y1")),
		tabTop = both(d("tab", "y0", "tabs", "y0")),
		headTop = both(d("head", "y0", "tab", "y0")),
		footBottom = both(d("tabs", "y1", "foot", "y1")),
		footInTab = both(d("tab", "y1", "foot", "y1")),
		scrollRoom = both((h("content") and h("scroll")) and h("content") - h("scroll") or nil),
		scrolled = both(d("scroll", "y0", "content", "y0")),
		rows = { top = both(h("topbar")), legend = both(h("legend")), bottom = both(h("bottombar")),
			above = both(d("topbar", "y1", "left", "y0")), under = both(d("left", "y1", "bottombar", "y0")) },
		-- the coverage row over the tabs' row (spec 11.14): coverRight =
		-- the side's right edge less the row's (0 or more: inside the side),
		-- coverTop = the row's top below the side's, coverAboveTab = the
		-- tab's column's top less the row's bottom (0 or more: clear of the
		-- tab's content), coverPastTabs = the row's left less the right
		-- edge of the indicators (0 or more: clear of both tabs)
		coverRight = both(d("side", "x1", "cover", "x1")),
		coverTop = both(d("cover", "y0", "side", "y0")),
		coverAboveTab = both(d("tab", "y0", "cover", "y1")),
		coverPastTabs = both((function()
			local a, b = d("cover", "x0", "indStops", "x1"), d("cover", "x0", "indLines", "x1")
			if a and b then return math.min(a, b) end
			return a or b
		end)()),
	}
end

-- A row's parts read against what was reckoned for them (the e2e's
-- layoutrect row1, BHP-46): order = the parts' names left to right,
-- r = { name = rect in screen px, row = the row's, inner = the rect whose
-- right edge is the row's inside (the next row) } (any may be missing),
-- scale: screen px per UI px (nil: no UI px), est = { parts = { name = UI
-- px }, gaps = { i = UI px between part i and i + 1 }, fixed = UI px of all
-- but free's parts and every gap, inner = UI px }, free = the parts that
-- take what is left (not counted in fixed). Values are { px, ui } (ui nil
-- without a scale). Returns
--   gaps: { from, to, px, ui, est, diff } per neighbour pair both read
--   diff: { name = the part's ui w less its est } (parts with both)
--   fixed: { px, ui, est, diff }: the first read part's left to the last's
--     right less the free parts' widths (all order's parts read only)
--   innerRight: inner's right edge; pastInner: the row's right edge less
--     inner's, and the last part's (lastPastInner), + past the inside
--   width: { row, inner } (px, ui) and inner's est
function geometry.rowRead(order, r, scale, est, free)
	r = type(r) == "table" and r or {}
	est = type(est) == "table" and est or {}
	local ep = type(est.parts) == "table" and est.parts or {}
	local eg = type(est.gaps) == "table" and est.gaps or {}
	local s = (num(scale) and scale > 0) and scale or nil
	local function both(v)
		if v == nil then return nil end
		return { px = v, ui = s and v / s or nil }
	end
	local function rc(k)
		local x = r[k]
		return (type(x) == "table" and num(x.x0) and num(x.x1)) and x or nil
	end
	local out = { gaps = {}, diff = {} }
	for i, k in ipairs(order or {}) do
		local a = rc(k)
		if a and s and num(ep[k]) then out.diff[k] = a.w / s - ep[k] end
		local nk = order[i + 1]
		local b = nk and rc(nk) or nil
		if a and b then
			local g = both(b.x0 - a.x1)
			g.from, g.to, g.est = k, nk, num(eg[i])
			if g.ui and g.est then g.diff = g.ui - g.est end
			out.gaps[#out.gaps + 1] = g
		end
	end
	local all = #(order or {}) > 0
	for _, k in ipairs(order or {}) do if not rc(k) then all = false end end
	if all then
		local isFree = {}
		for _, k in ipairs(free or {}) do isFree[k] = true end
		local v = rc(order[#order]).x1 - rc(order[1]).x0
		for _, k in ipairs(order) do if isFree[k] then v = v - rc(k).w end end
		out.fixed = both(v)
		out.fixed.est = num(est.fixed)
		if out.fixed.ui and out.fixed.est then out.fixed.diff = out.fixed.ui - out.fixed.est end
	end
	local inner, row = rc("inner"), rc("row")
	if inner then
		out.innerRight = both(inner.x1)
		if row then out.pastInner = both(row.x1 - inner.x1) end
		local last = order and order[#order] and rc(order[#order]) or nil
		if last then out.lastPastInner = both(last.x1 - inner.x1) end
	end
	out.width = { row = row and both(row.w) or nil, inner = inner and both(inner.w) or nil, innerEst = num(est.inner) }
	return out
end

-- Where a point of the map (px, py in map pixels) falls on the screen if
-- the widget's rectangle r (screen pixels) spans the map's WIDTH x HEIGHT:
-- x, y, or nil.
function geometry.onRect(r, px, py)
	if type(r) ~= "table" or not r.x0 then return nil end
	return r.x0 + px / geometry.WIDTH * r.w, r.y0 + py / geometry.HEIGHT * r.h
end

-- Where a square d pixels wide goes on the map for its middle at world
-- (x, y) (a stop's range disc, present.FILL): px, py its middle in pixels,
-- h, v the FloatingLayoutChild's place by marker()'s rule (its left side at
-- h * (WIDTH - d), its top at v * (HEIGHT - d)), which puts the middle at
-- px, py for any d: h runs below 0 or past 1 when the square crosses the
-- map's edge (the map cuts it there). ui.lua places no disc
-- wider than present.FILL.MAX_SIZE (a wider one was drawn as an ellipse,
-- BHP-33); a square exactly as wide (or high) as the map has no fraction
-- at all: 0 then. clipped: a part
-- lies past the map's edge; visible: some part is on the map. nil for a
-- place or a d that is no finite number.
function geometry.fillBox(v, x, y, d)
	if not finite(x) or not finite(y) or not finite(d) or d <= 0 then return nil end
	local px, py = geometry.project(v, x, y)
	local r = d / 2
	local W, H = geometry.WIDTH, geometry.HEIGHT
	local fw, fh = W - d, H - d
	local out = { px = px, py = py, size = d,
		h = math.abs(fw) > 1e-9 and (px - r) / fw or 0, v = math.abs(fh) > 1e-9 and (py - r) / fh or 0 }
	out.clipped = px - r < 0 or py - r < 0 or px + r > W or py + r > H
	out.visible = px + r > 0 and py + r > 0 and px - r < W and py - r < H
	return out
end

-- The mean of the points {x, y} (a station's catchment points: its mark
-- goes in the middle of the station). Points
-- without finite x and y are left out; nil when none is left.
function geometry.centroid(points)
	local sx, sy, n = 0, 0, 0
	for _, p in ipairs(type(points) == "table" and points or {}) do
		if type(p) == "table" and finite(p.x) and finite(p.y) then
			sx, sy, n = sx + p.x, sy + p.y, n + 1
		end
	end
	if n == 0 then return nil end
	return sx / n, sy / n
end

-- Where the map draws a place's mark: a stop's counting point (cx, cy:
-- the middle of its stations' catchment areas, read.groupCentre, where its
-- range disc goes; spec 11.5) when it has one, else its mark point (mx,
-- my: a station's middle, read.stationCentre; the hubs and the train
-- stations), else the point the window works with (x, y). The ways, the
-- stops' spacing and the hub's nearness keep x, y (only
-- the drawn place moves); the coverage counts from cx, cy (coverage.at). The
-- lines drawn from a mark start here too, so they meet it.
function geometry.markAt(p)
	if type(p) ~= "table" then return nil end
	if finite(p.cx) and finite(p.cy) then return p.cx, p.cy end
	if finite(p.mx) and finite(p.my) then return p.mx, p.my end
	return p.x, p.y
end

-- Liang-Barsky: the part of segment a-b inside the box, or nil.
function geometry.clipSegment(ax, ay, bx, by, box)
	local t0, t1 = 0, 1
	local dx, dy = bx - ax, by - ay
	local checks = { { -dx, ax - box.minx }, { dx, box.maxx - ax }, { -dy, ay - box.miny }, { dy, box.maxy - ay } }
	for _, c in ipairs(checks) do
		local p, q = c[1], c[2]
		if p == 0 then
			if q < 0 then return nil end
		else
			local r = q / p
			if p < 0 then
				if r > t1 then return nil end
				if r > t0 then t0 = r end
			else
				if r < t0 then return nil end
				if r < t1 then t1 = r end
			end
		end
	end
	return ax + t0 * dx, ay + t0 * dy, ax + t1 * dx, ay + t1 * dy
end

-- A polyline cut to the box: { {x,y}, ... } -> list of polylines inside it.
function geometry.clipPolyline(points, box)
	local out, cur = {}, nil
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local x0, y0, x1, y1 = geometry.clipSegment(a.x, a.y, b.x, b.y, box)
		if x0 then
			if not cur or cur[#cur].x ~= x0 or cur[#cur].y ~= y0 then
				cur = { { x = x0, y = y0 } }
				out[#out + 1] = cur
			end
			cur[#cur + 1] = { x = x1, y = y1 }
			if x1 ~= b.x or y1 ~= b.y then cur = nil end
		else
			cur = nil
		end
	end
	return out
end

-- A polyline in the Chart's units (xs, ys), moved by (-du, -dt) and cut to
-- the Chart's 0..1 box, or to box ({ minx, maxx, miny, maxy }: the Chart's
-- axis range, geometry.chartBox): a list of { xs, ys } pieces, as
-- clipPolyline cuts one in world metres. A drag of the map only shifts the
-- lines it worked out before (ui.lua keeps them in those units), so the drag
-- does this and no street, route or track is walked again.
local UNIT = { minx = 0, maxx = 1, miny = 0, maxy = 1 }
function geometry.shiftClip(xs, ys, du, dt, box)
	box = box or UNIT
	local out, cur = {}, nil
	for i = 1, #xs - 1 do
		local bx, by = xs[i + 1] - du, ys[i + 1] - dt
		local x0, y0, x1, y1 = geometry.clipSegment(xs[i] - du, ys[i] - dt, bx, by, box)
		if x0 then
			if not cur or cur.xs[#cur.xs] ~= x0 or cur.ys[#cur.ys] ~= y0 then
				cur = { xs = { x0 }, ys = { y0 } }
				out[#out + 1] = cur
			end
			cur.xs[#cur.xs + 1], cur.ys[#cur.ys + 1] = x1, y1
			if x1 ~= bx or y1 ~= by then cur = nil end
		else
			cur = nil
		end
	end
	return out
end

-- How far a bend's point may go from the street's point, in d: up to it a
-- bend's point is where its two moved pieces meet, past it (a turn of more
-- than 120 degrees) see joinAt. 2 keeps every point within 2 d of the
-- street's point, so a hairpin's inner point does not land far off where
-- the street bends. (It does not keep a piece shorter than the way back of
-- an inner corner from folding back: any offset of more than such a piece
-- does so.)
geometry.MITER_LIMIT = 2

-- The point(s) at a bend p of a polyline moved by d along its pieces' unit
-- normals a (the piece before) and b (the piece after), u the unit direction
-- of the piece before, same whether both pieces move to one side of their
-- way, added to out. Both moved pieces stay parallel to their street at d
-- (the lines did not look parallel to
-- the street; the mean of a and b moved by d gave a 90 degree bend's corner
-- 0.71 d off its pieces): the point where the two moved pieces meet,
-- (a + b) d / (1 + a.b), d / cos(theta / 2) from p (theta the bend's angle).
-- Past MITER_LIMIT: on the outer side of the bend two points, p + a d and
-- p + b d (the corner cut, the pieces still parallel); on the inner side
-- the meeting point comes back MITER_LIMIT d along the bisector (two points
-- there would run each piece past the other and back). A way that turns
-- back on itself (a + b about 0) has no bisector: the two points, a step
-- across the street. Where the side changes (not same) the pieces lie on
-- the street's two sides: past the limit (a turn of 60 degrees or less, a
-- straight street) the two points too, a step across it at p; the inner
-- side's bisector would run back along the street and across it.
local function joinAt(out, p, a, b, u, d, same)
	if d < 0 then a, b, d = { x = -a.x, y = -a.y }, { x = -b.x, y = -b.y }, -d end
	local mx, my = a.x + b.x, a.y + b.y
	local c2 = 1 + a.x * b.x + a.y * b.y -- 2 cos^2(theta / 2)
	local L = geometry.MITER_LIMIT
	if c2 * L * L > 2 then
		out[#out + 1] = { x = p.x + mx * d / c2, y = p.y + my * d / c2 }
		return
	end
	local ml = math.sqrt(mx * mx + my * my)
	-- inner side: the moved pieces meet behind p (b turns against u)
	if same and ml > 1e-6 and b.x * u.x + b.y * u.y < 0 then
		out[#out + 1] = { x = p.x + mx / ml * L * d, y = p.y + my / ml * L * d }
		return
	end
	out[#out + 1] = { x = p.x + a.x * d, y = p.y + a.y * d }
	out[#out + 1] = { x = p.x + b.x * d, y = p.y + b.y * d }
end

-- A polyline moved sideways by d metres (to the left of its direction for
-- d > 0), each piece parallel to its own at d; a bend's point as joinAt
-- (one point, or two at a sharp bend). Pieces of no length are skipped;
-- fewer than two distinct points give an empty list. (The map drew a
-- street's track so, as two rails, until 2026-11-30: it
-- colours the street's own line now; no caller in the mod since, the tests
-- keep it as sideOffset's twin.)
function geometry.offset(points, d)
	local pts = {}
	for _, p in ipairs(type(points) == "table" and points or {}) do
		if finite(p.x) and finite(p.y) then
			local last = pts[#pts]
			if not last or last.x ~= p.x or last.y ~= p.y then pts[#pts + 1] = p end
		end
	end
	if #pts < 2 or not finite(d) then return {} end
	local normals, dirs = {}, {}
	for i = 1, #pts - 1 do
		local dx, dy = pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y
		local len = math.sqrt(dx * dx + dy * dy)
		dirs[i] = { x = dx / len, y = dy / len }
		normals[i] = { x = -dy / len, y = dx / len }
	end
	local out = {}
	for i, p in ipairs(pts) do
		local a, b = normals[i - 1], normals[i]
		if a and b then
			joinAt(out, p, a, b, dirs[i - 1], d, true)
		else
			local n = a or b
			out[#out + 1] = { x = p.x + n.x * d, y = p.y + n.y * d }
		end
	end
	return out
end

-- A route moved off the street's middle to the side its lanes are on:
-- sides[i] is the side of piece i (points[i] -> points[i +
-- 1]) as roads.stepsWay gives it, 1 = left of the way's direction, -1 =
-- right, nil = not known (no lane read: a piece from a mark to its street,
-- between two streets inside a station). A piece not known takes the side of
-- the known piece before it, the first ones that of the first known piece;
-- with no known piece the points stay where they are (a leg of the planner's
-- own search, a straight leg).
-- Each piece moves by d (metres; the map gives a fixed number of its
-- pixels) to its side, parallel to its street; a bend's point as
-- geometry.offset (joinAt: where the moved pieces meet, two points at a
-- sharp bend), so a bend stays joined. Where the side changes the moved
-- pieces meet at a turn of more than 60 degrees; at a slighter one and on a
-- straight street the line steps across the street at the point (two
-- points). Returns the points (one more for each two-point
-- bend) and what it did: "left", "right", "mixed" or "none" (not moved).
function geometry.sideOffset(points, sides, d)
	local pts, ps = {}, {}
	sides = type(sides) == "table" and sides or {}
	-- the points that are points, each once in a row; a kept piece takes
	-- the side of a known piece among the ones it stands for
	local lastIdx = nil
	for i, p in ipairs(type(points) == "table" and points or {}) do
		if type(p) == "table" and finite(p.x) and finite(p.y) then
			local last = pts[#pts]
			if not last or last.x ~= p.x or last.y ~= p.y then
				if last then
					local s = nil
					for k = i - 1, lastIdx, -1 do
						if sides[k] == 1 or sides[k] == -1 then s = sides[k]; break end
					end
					ps[#pts] = s or false
				end
				pts[#pts + 1] = { x = p.x, y = p.y }
				lastIdx = i
			end
		end
	end
	if #pts < 2 or not finite(d) or d == 0 then return pts, "none" end
	local first = nil
	for k = 1, #pts - 1 do
		if ps[k] then first = ps[k]; break end
	end
	if not first then return pts, "none" end
	local cur, left, right = first, 0, 0
	for k = 1, #pts - 1 do
		if ps[k] then cur = ps[k] end
		ps[k] = cur
		if cur == 1 then left = left + 1 else right = right + 1 end
	end
	local normals, dirs = {}, {}
	for k = 1, #pts - 1 do
		local dx, dy = pts[k + 1].x - pts[k].x, pts[k + 1].y - pts[k].y
		local len = math.sqrt(dx * dx + dy * dy)
		dirs[k] = { x = dx / len, y = dy / len }
		normals[k] = { x = -dy / len * ps[k], y = dx / len * ps[k] }
	end
	local out = {}
	for k, p in ipairs(pts) do
		local a, b = normals[k - 1], normals[k]
		if a and b then
			joinAt(out, p, a, b, dirs[k - 1], d, ps[k - 1] == ps[k])
		else
			local n = a or b
			out[#out + 1] = { x = p.x + n.x * d, y = p.y + n.y * d }
		end
	end
	return out, (left > 0 and right > 0) and "mixed" or (left > 0 and "left" or "right")
end

-- Dashes along a polyline: list of 2-point pieces (dash, gap in world m).
function geometry.dashes(points, dash, gap)
	local out = {}
	if dash <= 0 then return out end
	local on, left = true, dash
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dy = b.x - a.x, b.y - a.y
		local len = math.sqrt(dx * dx + dy * dy)
		local pos = 0
		while len > 0 and pos < len do
			local step = math.min(left, len - pos)
			if on then
				out[#out + 1] = { { x = a.x + dx * pos / len, y = a.y + dy * pos / len },
					{ x = a.x + dx * (pos + step) / len, y = a.y + dy * (pos + step) / len } }
			end
			pos = pos + step
			left = left - step
			if left <= 1e-9 then
				on = not on
				left = on and dash or gap
			end
		end
	end
	-- join dashes that continue over a bend into one piece
	local joined = {}
	for _, d in ipairs(out) do
		local last = joined[#joined]
		if last and last[#last].x == d[1].x and last[#last].y == d[1].y then
			last[#last + 1] = d[2]
		else
			joined[#joined + 1] = d
		end
	end
	return joined
end

-- The current group's line cut for the flowing blink (spike, 2026-11-30:
-- o-- / -o- / --o): pieces of segLen metres along the way, the
-- piece from s to s + segLen in set k = floor(s / segLen) % n + 1, so set 1
-- is at the line's start and 1, 2, 3, 1, 2, 3 ... follow its direction.
-- s0 is where points[1] lies on the whole line (the legs before it), so the
-- sets go on over the stops; dash, gap (optional) also leave the dashes out
-- as geometry.dashes does, its pattern starting again at points[1]. The map
-- gives none since the routes have no dashes (the list of 2026-11-30, 5): a
-- solid leg and a thin see-through one are cut alike, with no gaps.
-- Neighbouring pieces of the same set join (n = 1, the plain blink: one
-- piece per dash or per leg). Returns { { points, k } }
-- and where the points end (s0 + their length). nil, an empty list, one
-- point, segLen not above 0 or n not a whole number from 1: no pieces.
function geometry.flowCut(points, segLen, n, s0, dash, gap)
	local out = {}
	s0 = finite(s0) and s0 or 0
	if type(points) ~= "table" or #points < 2 or not finite(segLen) or segLen <= 0
		or not finite(n) or n < 1 or n % 1 ~= 0 then
		return out, s0
	end
	local dashed = finite(dash) and dash > 0 and finite(gap) and gap >= 0
	local period = dashed and (dash + gap) or nil
	-- a boundary met within eps counts as passed: the next step starts in
	-- the next piece, and each step is at least eps long (no endless loop)
	local eps = segLen * 1e-9
	local s, cur = s0, nil
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		if type(a) == "table" and type(b) == "table" and finite(a.x) and finite(a.y) and finite(b.x) and finite(b.y) then
			local dx, dy = b.x - a.x, b.y - a.y
			local len = math.sqrt(dx * dx + dy * dy)
			local pos = 0
			while len - pos > eps do
				local sv = s + pos
				local idx = math.floor((sv + eps) / segLen)
				local k = idx % n + 1
				local step = math.min((idx + 1) * segLen - sv, len - pos)
				local on = true
				if dashed then
					local ph = (sv - s0 + eps) % period
					on = ph < dash
					step = math.min(step, (on and dash or period) - ph + eps)
				end
				step = math.max(step, eps)
				local p1 = { x = a.x + dx * math.min(1, (pos + step) / len), y = a.y + dy * math.min(1, (pos + step) / len) }
				if on then
					if cur and cur.k == k then
						cur.points[#cur.points + 1] = p1
						cur.len = cur.len + step
					else
						cur = { k = k, len = step, points = { { x = a.x + dx * pos / len, y = a.y + dy * pos / len }, p1 } }
						out[#out + 1] = cur
					end
				else
					cur = nil
				end
				pos = pos + step
			end
			s = s + len
		else
			-- a point that is not one: the line breaks there
			cur = nil
		end
	end
	-- the slivers a boundary met within eps leaves
	local kept = {}
	for _, p in ipairs(out) do
		if p.len > eps * 10 then kept[#kept + 1] = { points = p.points, k = p.k } end
	end
	return kept, s
end

-- Street edges into as few polylines as possible: edges sharing a node
-- with exactly one other edge are joined. edges: { {node0, node1, x0, y0,
-- x1, y1} }. Fewer pieces = fewer chart series. Each polyline also holds
-- the ids of its edges in its order (.edges; an edge without an id leaves a
-- gap out), so the e2e can name the streets a series draws.
function geometry.chainEdges(edges)
	local valid, ends = {}, {}
	for _, e in ipairs(type(edges) == "table" and edges or {}) do
		if type(e) == "table" and finite(e.x0) and finite(e.y0) and finite(e.x1) and finite(e.y1)
			and e.node0 ~= nil and e.node1 ~= nil then
			valid[#valid + 1] = e
			for _, n in ipairs({ e.node0, e.node1 }) do
				ends[n] = (ends[n] or 0) + 1
			end
		end
	end
	local byNode = {}
	for i, e in ipairs(valid) do
		for _, n in ipairs({ e.node0, e.node1 }) do
			byNode[n] = byNode[n] or {}
			byNode[n][#byNode[n] + 1] = i
		end
	end
	local used, out = {}, {}
	local function walk(line, node, from, ids)
		-- extend the line through nodes of degree 2
		local guard = 0
		while ends[node] == 2 and guard < #valid do
			guard = guard + 1
			local nextIdx
			for _, j in ipairs(byNode[node]) do
				if not used[j] and j ~= from then nextIdx = j end
			end
			if not nextIdx then break end
			used[nextIdx] = true
			local e = valid[nextIdx]
			if e.id ~= nil then ids[#ids + 1] = e.id end
			if e.node0 == node then
				line[#line + 1] = { x = e.x1, y = e.y1 }
				node = e.node1
			else
				line[#line + 1] = { x = e.x0, y = e.y0 }
				node = e.node0
			end
			from = nextIdx
		end
	end
	for i, e in ipairs(valid) do
		if not used[i] then
			used[i] = true
			local fwd, fwdIds = { { x = e.x0, y = e.y0 }, { x = e.x1, y = e.y1 } }, {}
			walk(fwd, e.node1, i, fwdIds)
			local back, backIds = { { x = e.x0, y = e.y0 } }, {}
			walk(back, e.node0, i, backIds)
			local line, ids = {}, {}
			for k = #back, 2, -1 do line[#line + 1] = back[k] end
			for _, p in ipairs(fwd) do line[#line + 1] = p end
			for k = #backIds, 1, -1 do ids[#ids + 1] = backIds[k] end
			if e.id ~= nil then ids[#ids + 1] = e.id end
			for _, id in ipairs(fwdIds) do ids[#ids + 1] = id end
			line.edges = ids
			out[#out + 1] = line
		end
	end
	return out
end

-- The streets as the fewest polylines, for the map's picture only (BHP-90):
-- unlike chainEdges a line goes on through a crossing, as chainEdges' cut at
-- every crossing made 513 lines of a town's 734 streets and the map's cap
-- dropped the outer ones. Each street is in exactly one line, once: the
-- lines are see-through, a street drawn twice is darker (a street listed
-- twice, the same id, is taken once). Same edges, same form of the answer
-- (points, .edges) as chainEdges, which the coloured lines keep.
--
-- At each node the street ends are paired, the straightest pairs first, so
-- a line runs on along its street; an odd node keeps one end over, where a
-- line ends. That leaves half as many lines as odd nodes, and closed rings;
-- a ring that meets another line is let into it at a node they share. No
-- set of lines is smaller. Work: the streets, and at each node the pairs of
-- its few ends.
function geometry.roadTrails(edges)
	-- an end of street i: 2 i - 1 at its node0, 2 i at its node1
	local valid, seen, nodes, at = {}, {}, {}, {}
	local px, py, ux, uy = {}, {}, {}, {}
	for _, e in ipairs(type(edges) == "table" and edges or {}) do
		if type(e) == "table" and finite(e.x0) and finite(e.y0) and finite(e.x1) and finite(e.y1)
			and e.node0 ~= nil and e.node1 ~= nil and not (e.id ~= nil and seen[e.id]) then
			if e.id ~= nil then seen[e.id] = true end
			local i = #valid + 1
			valid[i] = e
			local a, b = 2 * i - 1, 2 * i
			px[a], py[a], px[b], py[b] = e.x0, e.y0, e.x1, e.y1
			-- the unit direction away from the end's node (0, 0: no length)
			local dx, dy = e.x1 - e.x0, e.y1 - e.y0
			local len = math.sqrt(dx * dx + dy * dy)
			if len > 0 then dx, dy = dx / len, dy / len end
			ux[a], uy[a], ux[b], uy[b] = dx, dy, -dx, -dy
			for k = a, b do
				local n = k == a and e.node0 or e.node1
				if not at[n] then
					at[n] = {}
					nodes[#nodes + 1] = n
				end
				at[n][#at[n] + 1] = k
			end
		end
	end
	-- how straight the way from end a's street into b's is: -1 straight on
	local function bend(a, b) return ux[a] * ux[b] + uy[a] * uy[b] end

	-- mate[end]: the end it goes on into at their node, nil: a line ends
	local mate = {}
	for _, n in ipairs(nodes) do
		local ends = at[n]
		if #ends == 2 then
			mate[ends[1]], mate[ends[2]] = ends[2], ends[1]
		elseif #ends > 2 then
			local pairsAt = {}
			for i = 1, #ends - 1 do
				for j = i + 1, #ends do
					pairsAt[#pairsAt + 1] = { a = ends[i], b = ends[j], bend = bend(ends[i], ends[j]) }
				end
			end
			table.sort(pairsAt, function(p, q)
				if p.bend ~= q.bend then return p.bend < q.bend end
				if p.a ~= q.a then return p.a < q.a end
				return p.b < q.b
			end)
			for _, p in ipairs(pairsAt) do
				if not mate[p.a] and not mate[p.b] then mate[p.a], mate[p.b] = p.b, p.a end
			end
		end
	end

	-- the other end of k's street
	local function other(k) return k % 2 == 1 and k + 1 or k - 1 end
	-- line[street]: the line it is in; up: the line a line was let into;
	-- ring[line]: whether it is closed
	local line, up, ring = {}, {}, {}
	local function mark(k, id)
		-- from end k out of its street and on, to the line's end (nil) or
		-- round to a street of the line
		local nextEnd = mate[k]
		while nextEnd do
			local i = math.ceil(nextEnd / 2)
			if line[i] then return true end
			line[i] = id
			nextEnd = mate[other(nextEnd)]
		end
		return false
	end
	for i = 1, #valid do
		if not line[i] then
			line[i], up[i] = i, i
			ring[i] = mark(2 * i, i)
			if not ring[i] then mark(2 * i - 1, i) end
		end
	end
	local function lineOf(k)
		local id = line[math.ceil(k / 2)]
		while up[id] ~= id do
			up[id] = up[up[id]]
			id = up[id]
		end
		return id
	end
	for _, n in ipairs(nodes) do
		local ends = at[n]
		if #ends > 2 then
			-- the ways through this node: a pair, or the end left over. Every
			-- ring here is let into the first one's line: their two ways
			-- through swap partners, the straighter of the two swaps
			local ways = {}
			for _, k in ipairs(ends) do
				if not mate[k] or k < mate[k] then ways[#ways + 1] = { k, mate[k] } end
			end
			local first = ways[1]
			for w = 2, #ways do
				local way = ways[w]
				local p, q = lineOf(first[1]), lineOf(way[1])
				if p ~= q and (ring[p] or ring[q]) then
					-- a line's end let the ring in: the pair comes first
					if not first[2] then first, way = way, first end
					local a, b, c, d = first[1], first[2], way[1], way[2]
					if d then
						if bend(a, d) + bend(b, c) < bend(a, c) + bend(b, d) then c, d = d, c end
						mate[a], mate[c], mate[b], mate[d] = c, a, d, b
					else
						if bend(b, c) < bend(a, c) then a, b = b, a end
						mate[a], mate[c], mate[b] = c, a, nil
					end
					first = { a, c }
					up[q] = p
					ring[p] = ring[p] and ring[q]
				end
			end
		end
	end

	local used, out = {}, {}
	-- the line from end k of its street, over it and on
	local function walk(k)
		local pts, ids = { { x = px[k], y = py[k] } }, {}
		while k and not used[math.ceil(k / 2)] do
			local i = math.ceil(k / 2)
			used[i] = true
			if valid[i].id ~= nil then ids[#ids + 1] = valid[i].id end
			local o = other(k)
			pts[#pts + 1] = { x = px[o], y = py[o] }
			k = mate[o]
		end
		pts.edges = ids
		out[#out + 1] = pts
	end
	-- the open lines from an end of theirs, then the rings from anywhere
	for k = 1, 2 * #valid do
		if not mate[k] and not used[math.ceil(k / 2)] then walk(k) end
	end
	for i = 1, #valid do
		if not used[i] then walk(2 * i - 1) end
	end
	return out
end

-- The n lines ({ {x, y}, ... }) nearest the middle of box ({ minx, maxx,
-- miny, maxy }), in the order they came (the map past its cap of street
-- lines, BHP-90). How near: the line's nearest point, by the greater of its
-- distance across in widths and up in heights of the box, so every line
-- that shows in the box (0.5 or less) comes before one that does not.
function geometry.nearestLines(lines, box, n)
	lines = type(lines) == "table" and lines or {}
	if #lines <= n then return lines end
	local W, H = box.maxx - box.minx, box.maxy - box.miny
	local cx, cy = (box.minx + box.maxx) / 2, (box.miny + box.maxy) / 2
	local function segment(a, b)
		local x, y = (a.x - cx) / W, (a.y - cy) / H
		local dx, dy = (b.x - cx) / W - x, (b.y - cy) / H - y
		local best = math.min(math.max(math.abs(x), math.abs(y)), math.max(math.abs(x + dx), math.abs(y + dy)))
		-- the greater of two such distances is least at an end, or where one
		-- of them is 0, or where they are the same
		local function try(num, den)
			local t = den ~= 0 and num / den or -1
			if t > 0 and t < 1 then best = math.min(best, math.max(math.abs(x + t * dx), math.abs(y + t * dy))) end
		end
		try(-x, dx)
		try(-y, dy)
		try(y - x, dx - dy)
		try(-x - y, dx + dy)
		return best
	end
	local order = {}
	for i, line in ipairs(lines) do
		local d = math.huge
		for k = 1, #line - 1 do d = math.min(d, segment(line[k], line[k + 1])) end
		order[i] = { i = i, d = d }
	end
	table.sort(order, function(p, q)
		if p.d ~= q.d then return p.d < q.d end
		return p.i < q.i
	end)
	local keep, out = {}, {}
	for k = 1, n do keep[order[k].i] = true end
	for i, line in ipairs(lines) do
		if keep[i] then out[#out + 1] = line end
	end
	return out
end

-- A filled square dot of size pixels centred on the chart point (x, y) (the
-- Chart's 0..1 axes), as one LINE series' points: a zigzag of horizontal
-- strokes step pixels apart. A Chart LINE is about 2 px thick whatever its
-- lineWidth (bhp5b.png: lineWidth 3 to 7 all drew 2 to 3 px at UI scale
-- 1.5, BHP-5), so one thick stroke drew a short flat dash; rows
-- closer than that thickness fill the square, drawn at lineWidth 3 (the
-- streets' width, measured about 2 screen px = 1.3 px at UI scale 1). Kept a
-- half dot inside the edges, so the chart's clip cuts none; free leaves the
-- point where it is (a dot outside 0..1, for a Chart whose axes are moved
-- instead of its points, ui.lua PAN_MODE "axis").
geometry.DOT_STEP, geometry.DOT_LINE = 1, 3
function geometry.dot(x, y, size, step, free)
	step = step or geometry.DOT_STEP
	local hx, hy = size / 2 / geometry.WIDTH, size / 2 / geometry.HEIGHT
	if not free then x, y = clamp(x, hx, 1 - hx), clamp(y, hy, 1 - hy) end
	local rows = math.max(2, math.ceil(size / step) + 1)
	local xs, ys = {}, {}
	for i = 0, rows - 1 do
		local yy = y - hy + 2 * hy * i / (rows - 1)
		local a, b = x - hx, x + hx
		if i % 2 == 1 then a, b = b, a end
		xs[#xs + 1], ys[#ys + 1] = a, yy
		xs[#xs + 1], ys[#ys + 1] = b, yy
	end
	return xs, ys
end

-- Buildings drawn as cells of cellPx pixels: one marker per cell with the
-- use that holds most capacity there and the highest level. At most limit
-- cells, so a big town does not flood the map with series: when the
-- buildings fill more cells than that, the cells grow to about the smallest
-- size that fits (doubling, then a bisection: about ten passes over the
-- buildings), rather than dropping the smallest. Cutting the list dropped
-- the cells of low-level houses first, and those buildings vanished from
-- the map (BHP-13: 719 read, 350 drawn); a coarser grid keeps every
-- building in some dot. A town that fits keeps the cellPx grid as it was.
--   buildings: { {x, y, cap, use = "R"|"C"|"I", level} }
-- hint (optional): a size in pixels at this view, of the cells drawn before
-- (ui.lua: the same cells in metres, halved or doubled after a zoom); used,
-- doubled until it fits, so a drag does not search again on every frame and
-- neither a drag nor a zoom makes the dots jump, as the count is not
-- monotone in the size. One under cellPx is not used.
-- box (optional): the world area to group, by default the view's; the map
-- groups the view and a margin around it once per zoom, so a drag within the
-- margin only moves the dots (ui.lua). The grid is fixed in the world (from
-- the south-west corner of all the buildings given, so a cell wide enough
-- holds them all), not to the view: a cell of the same size in metres is
-- the same cell in every view, and a size doubled or halved splits or joins
-- whole cells. A grid from the view's corner put other buildings together
-- at each zoom, and their dots moved off in all directions instead of
-- spreading out from the middle (BHP-20).
-- Returns the cells (largest by capacity first) and
-- { cellPx = the size used, inView = buildings in the box, covered =
-- buildings in a returned cell }.
function geometry.buildingCells(v, buildings, cellPx, limit, hint, box)
	local b = box or geometry.bounds(v)
	local sc = geometry.scale(v)
	local ax, ay = math.huge, math.huge
	local inView = {}
	local farX, farY = 0, 0
	for _, bd in ipairs(type(buildings) == "table" and buildings or {}) do
		if type(bd) == "table" and finite(bd.x) and finite(bd.y) then
			ax, ay = math.min(ax, bd.x), math.min(ay, bd.y)
			if bd.x >= b.minx and bd.x <= b.maxx and bd.y >= b.miny and bd.y <= b.maxy then
				inView[#inView + 1] = bd
			end
		end
	end
	for _, bd in ipairs(inView) do farX, farY = math.max(farX, bd.x - ax), math.max(farY, bd.y - ay) end
	local function group(size)
		local cells, list = {}, {}
		local w = size * sc
		for _, bd in ipairs(inView) do
			-- a number, not a string: a cell is at least 8 px of at least
			-- 0.05 m (geometry.fit's 200 m at MAX_ZOOM), so a town some
			-- km across has rows < 2^16, well inside the 2^20 per column
			local key = math.floor((bd.x - ax) / w) * 1048576 + math.floor((bd.y - ay) / w)
			local c = cells[key]
			if not c then
				c = { sx = 0, sy = 0, n = 0, cap = 0, use = {}, level = 1 }
				cells[key] = c
				list[#list + 1] = c
			end
			local cap = finite(bd.cap) and bd.cap or 0
			c.sx, c.sy, c.n, c.cap = c.sx + bd.x, c.sy + bd.y, c.n + 1, c.cap + cap
			local u = bd.use or "R"
			c.use[u] = (c.use[u] or 0) + math.max(cap, 1)
			c.level = math.max(c.level, finite(bd.level) and clamp(math.floor(bd.level), 1, 4) or 1)
		end
		return list
	end
	-- a cell this wide (pixels) holds every building of the box in one
	local widest = 2 * math.max(geometry.WIDTH, geometry.HEIGHT, (b.maxx - b.minx) / sc, (b.maxy - b.miny) / sc,
		farX / sc, farY / sc)
	-- the hint's size in pixels may come back from metres a hair under
	-- cellPx (8 px * scale / scale)
	local usable = finite(hint) and hint >= cellPx * (1 - 1e-9)
	local list
	if limit and limit < 1 then
		list = {}
	elseif usable then
		-- the cells of before, joined two by two until they fit
		local size = hint
		list = group(size)
		while limit and #list > limit and size <= widest do
			size = size * 2
			list = group(size)
		end
		cellPx = size
	else
		list = group(cellPx)
	end
	if not usable and limit and limit >= 1 and #list > limit then
		-- the size doubles until it fits (a cell wider than the whole map
		-- holds every building, so this ends), then halves the gap to the
		-- last size that did not: the count is not strictly monotone in the
		-- size (a regular grid of houses aliases), so keep the best that fit.
		-- Growing by a fixed factor overshot: town 42's 20 x 20 grid went
		-- from 8 to 30 px cells and looked half empty
		local lo, hi, hiList = cellPx, cellPx, list
		repeat
			lo, hi = hi, math.min(hi * 2, widest + 1)
			hiList = group(hi)
		until #hiList <= limit or hi > widest
		-- 5 halvings: within 1 px of the size, for the doubling's 8 px
		-- or 16 px gap in a town of hundreds to a few thousand buildings
		for _ = 1, 5 do
			local mid = (lo + hi) / 2
			local l = group(mid)
			if #l <= limit then hi, hiList = mid, l else lo = mid end
		end
		cellPx, list = hi, hiList
	end
	table.sort(list, function(a, c) return a.cap > c.cap end)
	local out, covered = {}, 0
	for i = 1, math.min(#list, limit or #list) do
		local c = list[i]
		local best, bestN = "R", -1
		for _, u in ipairs({ "R", "C", "I" }) do
			if (c.use[u] or 0) > bestN then best, bestN = u, c.use[u] or 0 end
		end
		out[#out + 1] = { x = c.sx / c.n, y = c.sy / c.n, use = best, level = c.level, cap = c.cap, n = c.n }
		covered = covered + c.n
	end
	return out, { cellPx = cellPx, inView = #inView, covered = covered }
end

-- A circle as a closed polyline (for the range of the stop under the mouse).
function geometry.circle(x, y, r, n)
	n = n or 32
	local out = {}
	for i = 0, n do
		local a = i / n * 2 * math.pi
		out[#out + 1] = { x = x + math.cos(a) * r, y = y + math.sin(a) * r }
	end
	return out
end

------------------------------------------------------------------------
-- the gaps the map's Chart keeps inside its box (BHP-31)
------------------------------------------------------------------------

-- the font the map's Charts carry (bhp.css.lua, Chart!bhp-map-chart) and
-- the UI scale (screen px per UI px) assumed until the map is measured
-- (the game's at BHP-31; ui.lua draws again once a measure differs)
geometry.CHART_FONT, geometry.CHART_SCALE = 1, 2

-- The box a Chart draws its axis range in, cut from its own rectangle (its
-- padding's inside) [ソース: disassembly of src/Lib/UI/Chart.cpp; 計測
-- within 1.5 px]: left = maxLabel + 2 + 6, right = (lastX +
-- 1) / 2 + 2, top = H, bottom = H + (H + 1) / 2 - 6, in screen pixels,
-- the halves cut to whole pixels. H: the height of the Chart's font's
-- characters; maxLabel: the widest axis label's width; lastX: the last x
-- label's width. The bottom is never below 0: the map does not draw past
-- its box to make up for a negative one (BHP-31's plan). Returns {
-- left, right, top, bottom }, or nil when an input is no finite number.
function geometry.chartInsets(H, maxLabel, lastX)
	if not (finite(H) and finite(maxLabel) and finite(lastX)) then return nil end
	return { left = maxLabel + 2 + 6, right = math.floor((lastX + 1) / 2) + 2, top = H,
		bottom = math.max(0, H + math.floor((H + 1) / 2) - 6) }
end

-- H (screen px) of a Chart's font of fontSize at the UI scale. The font's
-- size on the screen is taken as floor(fontSize x scale + 0.5) and H as
-- twice that: at fontSize 1 and scale 2 that is 4, which the measure fits
-- (measured: the lines 3.7 to 4.7 screen px below the marks at the
-- top, 0 to 1 at the bottom, so top 4 and bottom 0). The rule itself is a
-- guess fitted to that one scale [推測: other scales not measured].
function geometry.chartFontH(fontSize, scale)
	return 2 * math.floor(fontSize * scale + 0.5)
end

-- How the map's Chart is fitted to its box: the Chart's rectangle in
-- screen pixels (rect: { w, h }, as e2e_bridge.measure gives px.chart, or
-- nil) gives its size and the UI scale (its width over geometry.WIDTH);
-- without a usable one (not measured yet, no node refs, an odd size) the
-- scale CHART_SCALE is assumed. Returns { scale, wpx, hpx (the box in
-- screen px, whole), fontSize, H, insets = chartInsets (labels "", so
-- their widths 0), measured (true: from rect) }.
function geometry.chartFit(rect)
	local W, Hm = geometry.WIDTH, geometry.HEIGHT
	local wpx, hpx, measured
	if type(rect) == "table" and finite(rect.w) and finite(rect.h) then
		wpx, hpx = math.floor(rect.w + 0.5), math.floor(rect.h + 0.5)
		-- a box of a quarter to 8 times the map's own size: anything else
		-- is no layout of the map (not laid out yet, a wrong unit)
		local s = wpx / W
		measured = s >= 0.25 and s <= 8 and hpx >= 0.25 * Hm and hpx <= 8 * Hm
	end
	local scale
	if measured then
		scale = wpx / W
	else
		scale = geometry.CHART_SCALE
		wpx, hpx = W * scale, Hm * scale
	end
	local fontH = geometry.chartFontH(geometry.CHART_FONT, scale)
	return { scale = scale, wpx = wpx, hpx = hpx, fontSize = geometry.CHART_FONT, H = fontH,
		insets = geometry.chartInsets(fontH, 0, 0), measured = measured == true }
end

-- The box of the data the fit's Chart shows, in the Chart's units of a view
-- at axis offset (0, 0): { minx, maxx, miny, maxy }, the gaps cut off 0..1
-- (y up: the top gap off maxy, the bottom one off miny).
function geometry.chartBox(fit)
	local i = fit.insets
	return { minx = i.left / fit.wpx, maxx = 1 - i.right / fit.wpx,
		miny = i.bottom / fit.hpx, maxy = 1 - i.top / fit.hpx }
end

-- The axis range to give the map's Chart for the data's 0..1 (moved by x0,
-- y0, ui.lua's "axis" drag) to span its whole box: the Chart draws its
-- range from left to wpx - right and from hpx - bottom up to top (screen px,
-- y down), so a range [x0 + left / wpx, x0 + 1 - right / wpx] puts u at u x
-- wpx, and likewise t (up) at (1 - t) x hpx from the top. Returns xMin,
-- xMax, yMin, yMax.
function geometry.chartAxes(x0, y0, fit)
	local b = geometry.chartBox(fit)
	return x0 + b.minx, x0 + b.maxx, y0 + b.miny, y0 + b.maxy
end

-- The groups' routes run this many map pixels off the street's middle, to
-- the side their lanes are on (ui.lua; the stops on a route line sit there)
geometry.ROUTE_OFFSET_PX = 5
-- The street stops' rectangles (spec 11.7; provisional values, to be seen in
-- a game), map pixels: length and width; the lines tab's current group's
-- length; at least minOffset off the street's middle (its line is 3 wide);
-- the lines tab's stops of a group are pieces on the route line
-- (ROUTE_OFFSET_PX off the middle, 2 px wider than the line: pieceWidth,
-- with an edge of the map's ground, border px)
geometry.STOP_RECT = { length = 9, width = 3, currentLength = 13, minOffset = 3.5,
	pieceWidth = { current = 6, other = 4 }, border = 1, frameWidth = 4 }

-- A street stop's platform drawn as a short thick line along its street
-- (spec 11.7: rectangles on both sides of the street, not a round
-- mark): its size in map pixels whatever the zoom (the platform's own 7.6 m
-- is about 6 px at the closest zoom, so a size in metres would be a dot at
-- most zooms).
-- The rectangle along the street a-b (world points) at the point (px, py)
-- moved across the street to off metres from its middle on side (1: the
-- left of a -> b, -1: the right), half metres each way along it: { x, y
-- (its middle), x0, y0, x1, y1 (its ends), side }, nil for a street of no
-- length.
local function rectOn(ax, ay, bx, by, px, py, side, off, half)
	local dx, dy = bx - ax, by - ay
	local L = math.sqrt(dx * dx + dy * dy)
	if not (L > 0) then return nil end
	local ux, uy = dx / L, dy / L
	local nx, ny = -uy, ux
	-- the point's foot on the street's line: the rectangle keeps its place
	-- along the street, only its distance across changes
	local t = (px - ax) * ux + (py - ay) * uy
	local cx, cy = ax + ux * t + nx * side * off, ay + uy * t + ny * side * off
	return { x = cx, y = cy, x0 = cx - ux * half, y0 = cy - uy * half, x1 = cx + ux * half, y1 = cy + uy * half,
		side = side }
end

-- A platform of the game's (box: { x, y, its BOUNDING_VOLUME's middle;
-- ex0, ey0, ex1, ey1, the ends of the street its terminal is on, read.
-- stopBoxes }) at map scale (metres per map pixel), lengthPx long: on the
-- side of the street its box is on, its middle offsetPx from the street's
-- middle (a stop on a group's route line, which runs that far off the
-- middle), or as far off as the box is but at least minPx (the street's
-- line is 3 px wide: a rectangle on it would hide in it). side (1, -1):
-- that side instead of the box's (geometry.platformSides). nil when the
-- box or its street is not whole.
function geometry.platformRect(box, scale, lengthPx, offsetPx, minPx, side)
	if type(box) ~= "table" or not (finite(box.x) and finite(box.y) and finite(box.ex0) and finite(box.ey0)
		and finite(box.ex1) and finite(box.ey1)) or not finite(scale) then
		return nil
	end
	local dx, dy = box.ex1 - box.ex0, box.ey1 - box.ey0
	local L = math.sqrt(dx * dx + dy * dy)
	if not (L > 0) then return nil end
	-- how far off the street's middle the box is, on which side
	local d = ((box.x - box.ex0) * -dy + (box.y - box.ey0) * dx) / L
	side = side or (d >= 0 and 1 or -1)
	local off = offsetPx and offsetPx * scale or math.max(math.abs(d), (minPx or 0) * scale)
	return rectOn(box.ex0, box.ey0, box.ex1, box.ey1, box.x, box.y, side, off, lengthPx / 2 * scale)
end

-- A rectangle filled the way geometry.dot fills a square, turned along a
-- street: its middle (x, y, metres), its way (ux, uy: any length but 0),
-- lengthPx along that way and widthPx across it (map px), at map scale
-- (metres per map pixel). A Chart LINE is about 2 px thick whatever its
-- lineWidth (geometry.dot, BHP-5), so one stroke as wide as the rectangle
-- drew it no wider than a route's line; rows along the length, at most
-- step px apart (geometry.DOT_STEP) from one long side to the other, joined
-- at their ends into one zigzag, fill it at lineWidth DOT_LINE: one series
-- a rectangle, as before. Returns its points ({ {x, y} }, metres), or nil
-- when a number is missing, the way has no length, or the rectangle has no
-- length or width.
function geometry.rectFill(x, y, ux, uy, lengthPx, widthPx, scale, step)
	if not (finite(x) and finite(y) and finite(ux) and finite(uy) and finite(lengthPx) and finite(widthPx)
		and finite(scale)) or not (lengthPx > 0 and widthPx > 0 and scale > 0) then
		return nil
	end
	local L = math.sqrt(ux * ux + uy * uy)
	if not (L > 0) then return nil end
	ux, uy = ux / L, uy / L
	local nx, ny = -uy, ux
	step = step or geometry.DOT_STEP
	local hl, hw = lengthPx / 2 * scale, widthPx / 2 * scale
	local rows = math.max(2, math.ceil(widthPx / step) + 1)
	local pts = {}
	for i = 0, rows - 1 do
		local w = -hw + 2 * hw * i / (rows - 1)
		local a, b = -hl, hl
		if i % 2 == 1 then a, b = b, a end
		pts[#pts + 1] = { x = x + ux * a + nx * w, y = y + uy * a + ny * w }
		pts[#pts + 1] = { x = x + ux * b + nx * w, y = y + uy * b + ny * w }
	end
	return pts
end

-- The same rectangle's frame, nothing in it: one line round it (its middle
-- on the rectangle's edge), on past the first corner so that corner is
-- joined as the others are. The line is up to 2 px thick (rectFill), so
-- widthPx is 4 or more (STOP_RECT.frameWidth) for the inside to be seen; in
-- map pixels, the same at every zoom. Its points, or nil as rectFill.
function geometry.rectFrame(x, y, ux, uy, lengthPx, widthPx, scale)
	if not (finite(x) and finite(y) and finite(ux) and finite(uy) and finite(lengthPx) and finite(widthPx)
		and finite(scale)) or not (lengthPx > 0 and widthPx > 0 and scale > 0) then
		return nil
	end
	local L = math.sqrt(ux * ux + uy * uy)
	if not (L > 0) then return nil end
	local lx, ly = ux / L * lengthPx / 2 * scale, uy / L * lengthPx / 2 * scale
	local wx, wy = uy / L * widthPx / 2 * scale, -ux / L * widthPx / 2 * scale
	local pts = {}
	for i, c in ipairs({ { -1, 1 }, { 1, 1 }, { 1, -1 }, { -1, -1 }, { -1, 1 }, { 1, 1 } }) do
		pts[i] = { x = x + c[1] * lx + c[2] * wx, y = y + c[1] * ly + c[2] * wy }
	end
	return pts
end

-- The distance from (px, py) to the segment (ax, ay)-(bx, by).
function geometry.pointSegDist(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local L2 = dx * dx + dy * dy
	local t = L2 > 0 and math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / L2)) or 0
	local qx, qy = ax + dx * t - px, ay + dy * t - py
	return math.sqrt(qx * qx + qy * qy)
end

-- Where a waypoint of a game line is on the map (the waypoints are
-- drawn as marks on the lines tab's map): its edgePos as
-- read.lineStops reads it, wp = { param (0..1 along its lane), x0, y0,
-- x1, y1 (its street's ends, node0 and node1, as read.streets), node0,
-- node1, from, to (its lane's conns: it runs from -> to) }. The param
-- runs from the lane's own start, so a lane
-- from node1 to node0 counts from node1. On the straight line between the
-- street's ends, as the map draws the street (a curved street's mark may
-- lie off its curve, as its line does). A param past 0..1 is kept at the
-- end. nil, why: no ends read, no param.
function geometry.waypointAt(wp)
	if type(wp) ~= "table" then return nil, "no waypoint" end
	local x0, y0, x1, y1 = wp.x0, wp.y0, wp.x1, wp.y1
	if type(x0) ~= "number" or type(y0) ~= "number" or type(x1) ~= "number" or type(y1) ~= "number" then
		return nil, "no street ends"
	end
	local p = wp.param
	if type(p) ~= "number" or p ~= p then return nil, "no param" end
	if p < 0 then p = 0 elseif p > 1 then p = 1 end
	-- the lane runs node1 -> node0: its param from x1, y1
	local back = wp.node0 ~= nil and wp.node1 ~= nil and wp.node0 ~= wp.node1
		and ((wp.from ~= nil and wp.from == wp.node1) or (wp.from == nil and wp.to ~= nil and wp.to == wp.node0))
	if back then p = 1 - p end
	return x0 + (x1 - x0) * p, y0 + (y1 - y0) * p
end

-- The side of its street each platform of a stop is on (1: the left of
-- ex0 -> ex1, -1: the right), by its box's middle against the straight line
-- between the street's ends, as the map draws the street. On a curved
-- street that line runs a few metres off the middle, and both platforms of
-- a stop may fall on one side of it: two on the
-- same street on one side are put one each side, the farther left one
-- left. { side per box }, nil for a box not whole.
function geometry.platformSides(boxes)
	local ds, sides = {}, {}
	boxes = type(boxes) == "table" and boxes or {}
	for i, b in ipairs(boxes) do
		if type(b) == "table" and finite(b.x) and finite(b.y) and finite(b.ex0) and finite(b.ey0)
			and finite(b.ex1) and finite(b.ey1) then
			local dx, dy = b.ex1 - b.ex0, b.ey1 - b.ey0
			local L = math.sqrt(dx * dx + dy * dy)
			if L > 0 then
				ds[i] = ((b.x - b.ex0) * -dy + (b.y - b.ey0) * dx) / L
				sides[i] = ds[i] >= 0 and 1 or -1
			end
		end
	end
	if #boxes == 2 and ds[1] and ds[2] and sides[1] == sides[2] and boxes[1].edge == boxes[2].edge
		and boxes[1].ex0 == boxes[2].ex0 and boxes[1].ey0 == boxes[2].ey0 then
		if ds[1] >= ds[2] then sides[1], sides[2] = 1, -1 else sides[1], sides[2] = -1, 1 end
	end
	return sides
end

-- A stop still to place at (x, y) on street e ({x0, y0, x1, y1}): one
-- rectangle each side, offPx from its middle ("停留所を置く" places a
-- platform each side), side 1 first. {} when the street has no length.
function geometry.plannedRects(x, y, e, scale, lengthPx, offPx)
	if type(e) ~= "table" or not (finite(x) and finite(y) and finite(e.x0) and finite(e.y0) and finite(e.x1)
		and finite(e.y1)) or not finite(scale) then
		return {}
	end
	local out = {}
	for _, side in ipairs({ 1, -1 }) do
		-- from the point's foot on the street (a candidate is on its
		-- middle already, coverage's edge middles)
		local r = rectOn(e.x0, e.y0, e.x1, e.y1, x, y, side, offPx * scale, lengthPx / 2 * scale)
		if not r then return {} end
		out[#out + 1] = r
	end
	return out
end

------------------------------------------------------------------------
-- a click on a group's line (spec 11.9): where the mouse was on the map
-- and which line is nearest
------------------------------------------------------------------------

-- In screen pixels (the spec's "画面 px"): a line within TOL_PX of the
-- press is hit; lines less than TIE_PX apart in that distance are as near
-- as each other (the click goes round their groups); a press moved more
-- than SLOP_PX before its release is no click (a drag). NUDGE: added to
-- the mouse's screen position before it is turned into the map's, the one
-- place for a correction should the e2e's lastPick show the clicks off the
-- lines by a fixed amount (BHP-31 found the Chart's own gaps that
-- way); 0 until something is measured.
geometry.PICK = { TOL_PX = 6, TIE_PX = 1, SLOP_PX = 4, NUDGE = { x = 0, y = 0 } }

-- The map pixel (0..WIDTH, 0..HEIGHT from the top left) of the mouse at
-- screen pixel (sx, sy), from the map's Chart's rectangle on the screen
-- (chart: { x0, y0, w, h } in screen px, e2e_bridge.measure's px.chart):
-- the Chart's axis range is fitted so the data's 0..1 spans its whole
-- rectangle (geometry.chartAxes, BHP-31), the marks are placed on the same
-- 640 x 520 (geometry.marker). That the mouse's x, y are screen pixels as
-- containsPosition takes them is not measured for the map [推測: the
-- group's card reads them so, ui.lua BhpCard]. Returns px, py and the
-- screen pixels per map pixel, or nil and why.
function geometry.screenToMap(chart, sx, sy)
	if not (finite(sx) and finite(sy)) then return nil, "no mouse position" end
	if type(chart) ~= "table" or not (finite(chart.x0) and finite(chart.y0) and finite(chart.w) and finite(chart.h))
		or chart.w <= 0 or chart.h <= 0 then
		return nil, "the map's rectangle on the screen was not measured"
	end
	local N = geometry.PICK.NUDGE
	local px = (sx + N.x - chart.x0) / chart.w * geometry.WIDTH
	local py = (sy + N.y - chart.y0) / chart.h * geometry.HEIGHT
	return px, py, chart.w / geometry.WIDTH
end

-- How far from (x, y) (metres) each group's line is, in screen pixels:
-- lines = { { group, points = { {x, y} } } } (the map's route lines as
-- drawn, off the street's middle), pxPerM: screen pixels per metre. Returns
-- { { group, d } }, each group once at its nearest, nearest first (ties
-- in the lines' order).
function geometry.routeHits(lines, x, y, pxPerM)
	local best, order = {}, {}
	for _, l in ipairs(type(lines) == "table" and lines or {}) do
		local pts = type(l) == "table" and l.points or nil
		if l.group ~= nil and type(pts) == "table" then
			local d = math.huge
			for i = 1, #pts - 1 do
				local a, b = pts[i], pts[i + 1]
				d = math.min(d, geometry.pointSegDist(x, y, a.x, a.y, b.x, b.y))
			end
			if #pts == 1 then d = math.sqrt((pts[1].x - x) ^ 2 + (pts[1].y - y) ^ 2) end
			if d < math.huge then
				if best[l.group] == nil then order[#order + 1] = l.group end
				if best[l.group] == nil or d < best[l.group] then best[l.group] = d end
			end
		end
	end
	local out = {}
	for i, g in ipairs(order) do out[#out + 1] = { group = g, d = best[g] * pxPerM, i = i } end
	table.sort(out, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		return a.i < b.i
	end)
	for _, h in ipairs(out) do h.i = nil end
	return out
end

-- The groups a click hits (geometry.routeHits' hits): the nearest line's
-- and those less than TIE_PX farther, all within TOL_PX. Returns the list
-- of group ids (none: {}) and the nearest distance (nil without lines).
function geometry.pickGroups(hits)
	local P = geometry.PICK
	local first = type(hits) == "table" and hits[1] or nil
	if not first then return {}, nil end
	local out = {}
	if first.d <= P.TOL_PX then
		for _, h in ipairs(hits) do
			if h.d <= P.TOL_PX and h.d < first.d + P.TIE_PX then out[#out + 1] = h.group end
		end
	end
	return out, first.d
end

-- Whether map pixel (px, py) is on one of marks ({ { px, py, w, h } }: a
-- mark's middle and size in map pixels): a press there is the mark's (the
-- hub's tag, a train station's mark), not a click on a line under it.
function geometry.onMark(marks, px, py)
	for _, mk in ipairs(type(marks) == "table" and marks or {}) do
		if math.abs(px - mk.px) <= mk.w / 2 and math.abs(py - mk.py) <= mk.h / 2 then return mk end
	end
	return nil
end

return geometry
