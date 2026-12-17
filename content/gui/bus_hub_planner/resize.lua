-- Bus Hub Planner: the planner's content follows the window's size (pure
-- Lua; ui.lua reads the window and draws, section.resizeLayout gives the
-- parts' sizes). The user, 2026-12-05: when the window grows, the tabs' width
-- stays and the map takes it; added height goes to the scrolled list; the
-- heads and feet keep their height, and the smallest size is about the size
-- it opens at.
--
-- The game tells a recipe nothing when the player drags the window's edge
-- (no size callback in build 40456's builtin.d.tl or gui.d.tl [ソース];
-- Window's onMovedChange is read by windowmove.lua, whether a drag of the
-- edge calls it is not on record), so the planner reads the window's size
-- by its id every POLL seconds (api.gui.byId.getSize, screen px once over
-- the viewport) on the main thread and compares it with the size the
-- window had when it opened at the base content (base): the difference,
-- over the UI scale (uiScale, below), is what the window has over its
-- least size. Only a size that holds for STABLE reads is laid out, so a
-- drag is not drawn again on every step, and only in section.RESIZE_STEP
-- steps. The layout sizes the side and the rows round the map, and asks
-- the map for its size in a StyleSheet (ui.lua).
--
-- Why a difference against the opening size and not the window's own UI
-- size: the window's title and borders are not on record, and whatever
-- they are, they are in both reads. A window that fits its content (not
-- dragged) grows with it by as much, so the difference stays what was laid
-- out and nothing draws again [推測: whether a dragged window keeps its
-- size while its content grows is not on record].
--
-- The map's own size is the one its Chart is measured at, not the one
-- asked (BUG.md BHP-48, the user's choice 2026-12-09: follow the stretch):
-- the Chart stretches with its parent (base's CSS gives Chart gravity
-- {-1, -1}, builtin.css.lua 1541-1543; ui.lua places it h = v = -1 in the
-- map's FloatingLayout) [ソース], a StyleSheet's size did not make it that
-- size [計測 E-20261205-bhp-ceb9: 940 x 720 asked, 780 x 520 UI came],
-- and a window dragged larger stretched it past even the base classes'
-- maxSize [計測 2026-12-09 testplay: 2532 x 882 screen px at the base
-- 640 x 520]. Drawn at the size asked, the map's 640 x 520 px spread over
-- another shape (the aspect changed) and a drag's px were no longer the
-- map's. So each draw takes the Chart's last measure over uiScale as the
-- map's WIDTH x HEIGHT (resize.mapSize), the map's step draws again when a
-- measure gives another (resize.wantsRefit), and the poll measures the
-- Chart again when it changed size without a draw (resize.follow). The
-- size asked is drawn only until the Chart was measured with a scale.
--
-- uiScale, the screen px per UI px: no API gives it [ソース: no scale in
-- build 40456's gui.d.tl, builtin.d.tl], and the Chart over WIDTH is no
-- measure of it once the Chart stretches. It is taken once a window, from
-- the first settled measure (two frames after a draw) of the base classes
-- whose width and height over 640 x (520 less the legend's line) agree
-- within SCALE_AGREE: a window that opens fits its content [推測: every
-- e2e's open measured 1280 x 1040 at scale 2], and a stretched Chart is
-- seldom stretched by the same factor both ways. Until then the map is
-- drawn at the size asked (as before BHP-48's fix).
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"

local resize = {}

resize.POLL = 0.25
resize.STABLE = 2
resize.ECHOES = 3
-- the width and the height of the base's Chart over its base size may
-- differ by this share and still be one UI scale (screen px are whole: 1
-- px in 1040 is 0.001)
resize.SCALE_AGREE = 0.01
-- draws made again in a row at one window size because a measure gave
-- another size, before the map keeps the size it has until the window or
-- the layout changes (resize.wantsRefit: a size that never settles would
-- draw for ever; nothing on the map is known to size the Chart by what it
-- draws [推測], so it is a guard only)
resize.REFIT_RUN = 3
-- the Chart read by the poll this far (screen px) off its last measure is
-- measured again (the window's edge dragged with no draw)
resize.REMEASURE_PX = 1

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- The follow state of one open planner (m.resize).
function resize.new()
	return { layout = section.resizeLayout(0, 0, geometry.BASE_WIDTH, geometry.BASE_HEIGHT), reads = 0, applies = 0 }
end

-- Whether the state lays out a larger size than the base.
function resize.enlarged(st)
	return type(st) == "table" and type(st.layout) == "table" and (st.layout.dw > 0 or st.layout.dh > 0)
end

-- The window's size in screen px from byId.getSize's { w, h } and the
-- viewport { w, h }: a top-level window's comes as fractions of the screen
-- [計測 2026-12-04, TF3 notes/gui], so both under 1.5 count as fractions.
-- nil when not usable.
function resize.windowPx(size, viewport)
	if type(size) ~= "table" or not finite(size.w) or not finite(size.h) or size.w <= 0 or size.h <= 0 then return nil end
	if size.w <= 1.5 and size.h <= 1.5 then
		if type(viewport) ~= "table" or not finite(viewport.w) or not finite(viewport.h) then return nil end
		return { w = size.w * viewport.w, h = size.h * viewport.h }
	end
	return { w = size.w, h = size.h }
end

-- One read of the window: win = { w, h } screen px (resize.windowPx) or
-- nil, scale = the UI scale the map was measured at (screen px per UI px)
-- or nil. Returns the layout to draw (section.resizeLayout) when it
-- differs from the one drawn, else nil; why says what the read did.
function resize.observe(st, win, scale)
	st.reads = st.reads + 1
	-- the window read is kept even when not followed (failed, forced): a
	-- held draw again of the map is let go when the window changes
	-- (resize.wantsRefit; the review of BHP-48's fix)
	local usable = type(win) == "table" and finite(win.w) and finite(win.h)
	if usable then st.window = { w = win.w, h = win.h } end
	if st.failed then return nil, "failed" end
	if st.forced then return nil, "forced" end
	if not usable then return nil, "no window size" end
	if not st.base then
		-- the opening size, taken only while the base content is drawn and
		-- the map's scale was measured, once STABLE reads agree (a base
		-- read before the window settled would be followed as a drag)
		if resize.enlarged(st) then return nil, "no base" end
		if not finite(scale) or scale <= 0 then return nil, "no scale" end
		local c = st.baseSeen
		if c and math.abs(c.w - win.w) <= 0.5 and math.abs(c.h - win.h) <= 0.5 then
			c.n = c.n + 1
		else
			st.baseSeen = { w = win.w, h = win.h, n = 1 }
			c = st.baseSeen
		end
		if c.n < resize.STABLE then return nil, "settling" end
		st.base, st.scale, st.baseSeen = { w = win.w, h = win.h }, scale, nil
		return nil, "base"
	end
	local L = section.resizeLayout((win.w - st.base.w) / st.scale, (win.h - st.base.h) / st.scale,
		geometry.BASE_WIDTH, geometry.BASE_HEIGHT)
	local p = st.pending
	if p and p.dw == L.dw and p.dh == L.dh then
		p.n = p.n + 1
	else
		st.pending = { dw = L.dw, dh = L.dh, n = 1 }
		p = st.pending
	end
	if L.dw == st.layout.dw and L.dh == st.layout.dh then return nil, "same" end
	if p.n < resize.STABLE then return nil, "moving" end
	-- the window grew by just what the last layout added (it fits its
	-- content) and still asks for more: the opening size was read wrong,
	-- and each draw would make the window larger again. ECHOES such in a
	-- row: back to the base, no more following (failed)
	local a = st.lastApply
	if a and (a.dw ~= 0 or a.dh ~= 0)
		and math.abs((win.w - a.win.w) / st.scale - a.dw) <= 1 and math.abs((win.h - a.win.h) / st.scale - a.dh) <= 1
		and (L.dw - st.layout.dw) * a.dw >= 0 and (L.dh - st.layout.dh) * a.dh >= 0 then
		st.echoes = (st.echoes or 0) + 1
		if st.echoes >= resize.ECHOES then
			st.failed = string.format("the window grew with its content %d times in a row (opening size %.0f x %.0f px)",
				st.echoes, st.base.w, st.base.h)
			return section.resizeLayout(0, 0, geometry.BASE_WIDTH, geometry.BASE_HEIGHT), "failed"
		end
	else
		st.echoes = 0
	end
	return L, "changed"
end

-- Takes L (section.resizeLayout) as the one laid out from now on. The
-- map's size and its view follow at the next draw (ui.lua, from the
-- Chart's measure: resize.mapSize), not here.
function resize.apply(st, L)
	local old = st.layout or section.resizeLayout(0, 0, geometry.BASE_WIDTH, geometry.BASE_HEIGHT)
	-- what this layout adds over the last, against the read that asked
	-- for it (observe's echo)
	st.lastApply = st.window and { win = { w = st.window.w, h = st.window.h }, dw = L.dw - old.dw, dh = L.dh - old.dh }
		or nil
	st.layout = L
	st.applies = st.applies + 1
end

-- Takes L into the open planner's model m (m.resize): the map is measured
-- again at the new layout (the Chart's measure of the old one is dropped,
-- so the next draw is at the size asked until the new one is measured) and
-- its lines are worked out again (m.mapRev). The caller draws the planner
-- again. Returns whether the layout changed.
function resize.applyTo(m, L)
	local st = m.resize
	if type(st) ~= "table" or type(L) ~= "table" then return false end
	if st.layout and st.layout.dw == L.dw and st.layout.dh == L.dh then return false end
	resize.apply(st, L)
	m.mapRects = nil
	m.mapRev = (m.mapRev or 0) + 1
	-- a new layout may settle at a new size: the draws again start over
	m.mapRefitRun, m.mapRefitHeld = 0, nil
	return true
end

-- The map's Chart of the last measure (m.mapRects, e2e_bridge.measureDraw):
-- { w, h, ... } screen px, or nil.
local function measuredChart(m)
	local r = type(m) == "table" and m.mapRects or nil
	local px = type(r) == "table" and r.px or nil
	local c = type(px) == "table" and px.chart or nil
	if type(c) ~= "table" or not finite(c.w) or not finite(c.h) or c.w <= 0 or c.h <= 0 then return nil end
	return c
end

-- Takes the UI scale (st.uiScale, see the header) from the open planner
-- m's last measure when it can: once a window, at the base classes, two
-- frames after the draw, the Chart's width and height over the base size
-- (less the legend's line drawn, m.legendExtraDrawn) agreeing within
-- SCALE_AGREE and within 0.25 to 8. A measure that disagrees is counted
-- once a draw (st.scaleSkipped, scaleSkip: its Chart). Returns the scale
-- or nil.
function resize.noteScale(m)
	local st = type(m) == "table" and m.resize or nil
	if type(st) ~= "table" then return nil end
	if st.uiScale then return st.uiScale end
	if resize.enlarged(st) then return nil end
	local r = m.mapRects
	if type(r) ~= "table" or r.draws ~= m.mapDraws or (r.frames or 0) < 2 then return nil end
	local c = measuredChart(m)
	if not c then return nil end
	local bh = geometry.BASE_HEIGHT - (tonumber(m.legendExtraDrawn) or 0)
	if bh <= 0 then return nil end
	local sw, sh = c.w / geometry.BASE_WIDTH, c.h / bh
	if sw >= 0.25 and sw <= 8 and math.abs(sw - sh) <= resize.SCALE_AGREE * sw then
		st.uiScale = sw
		st.uiScaleAt = { w = c.w, h = c.h, draw = m.mapDraws }
		return sw
	end
	if st.scaleSkipDraw ~= m.mapDraws then
		st.scaleSkipDraw = m.mapDraws
		st.scaleSkipped = (st.scaleSkipped or 0) + 1
		st.scaleSkip = { w = c.w, h = c.h, draw = m.mapDraws }
	end
	return nil
end

-- The size to draw the map at (UI px, whole): the Chart's last measure
-- over the UI scale ("measured"), else the size asked, askedW x askedH
-- ("asked" with a scale but no usable measure, "no scale" before the
-- scale was taken). A measure off the size asked by more than 4 times
-- either way is no layout of the map (not laid out yet, a wrong unit,
-- as geometry.chartFit's): the size asked. Returns w, h, from.
function resize.mapSize(m, askedW, askedH)
	local st = type(m) == "table" and m.resize or nil
	local s = type(st) == "table" and st.uiScale or nil
	if not finite(s) or s <= 0 then return askedW, askedH, "no scale" end
	local c = measuredChart(m)
	if c and finite(askedW) and finite(askedH) and askedW > 0 and askedH > 0 then
		local w, h = c.w / s, c.h / s
		if w >= askedW / 4 and w <= askedW * 4 and h >= askedH / 4 and h <= askedH * 4 then
			return math.floor(w + 0.5), math.floor(h + 0.5), "measured"
		end
	end
	return askedW, askedH, "asked"
end

-- Whether the map must be drawn again to fit its Chart (the map's step,
-- each frame): the last draw's measure gives another size than the draw
-- was made at (m.mapPx: resize.mapSize's w, h and the size asked), or
-- another box than its fit (m.mapFit, geometry.chartFit: BHP-31, the first
-- draw assumes CHART_SCALE). Once a draw (m.mapRefitDraw). The same both
-- marks the fit measured and ends a run (m.mapRefitRun). REFIT_RUN draws
-- again in a row while the window keeps its size hold the size drawn
-- (m.mapRefitHeld: the Chart then; mapRefitHolds counts them) until the
-- window read (m.resize.window) or the layout (resize.applyTo) changes: a
-- window that keeps its size settles its Chart in one or two draws, and a
-- Chart whose size follows what is drawn would otherwise draw for ever.
-- Takes the UI scale first (resize.noteScale).
function resize.wantsRefit(m)
	if type(m) ~= "table" then return false end
	pcall(resize.noteScale, m)
	-- another window size: a new run
	local win = type(m.resize) == "table" and m.resize.window or nil
	local key = m.mapRefitWin
	if type(win) == "table" and finite(win.w) and finite(win.h)
		and (type(key) ~= "table" or math.abs(win.w - key.w) > 1 or math.abs(win.h - key.h) > 1) then
		m.mapRefitWin = { w = win.w, h = win.h }
		m.mapRefitRun, m.mapRefitHeld = 0, nil
	end
	local fit, r, drawn = m.mapFit, m.mapRects, m.mapPx
	if type(fit) ~= "table" or type(r) ~= "table" or r.draws ~= m.mapDraws then return false end
	if m.mapRefitDraw == m.mapDraws then return false end
	local c = measuredChart(m)
	local now = geometry.chartFit(c)
	local fitOff = now.measured and (now.wpx ~= fit.wpx or now.hpx ~= fit.hpx)
	local sizeOff = false
	if type(drawn) == "table" then
		local w, h, from = resize.mapSize(m, drawn.askedW, drawn.askedH)
		sizeOff = from == "measured" and (w ~= drawn.w or h ~= drawn.h)
	end
	if not fitOff and not sizeOff then
		if now.measured then
			fit.measured = true
			m.mapRefitRun, m.mapRefitHeld = 0, nil
		end
		return false
	end
	if m.mapRefitHeld then return false end
	if (m.mapRefitRun or 0) >= resize.REFIT_RUN then
		m.mapRefitHeld = c and { w = c.w, h = c.h, draw = m.mapDraws } or nil
		m.mapRefitHolds = (m.mapRefitHolds or 0) + 1
		return false
	end
	m.mapRefitRun = (m.mapRefitRun or 0) + 1
	m.mapRefitDraw = m.mapDraws
	return true
end

-- One step of the follow (main thread, every POLL s). chartNow() (optional):
-- the map's Chart on the screen now (e2e_bridge.chartNow, screen px) or
-- nil; remeasure() (optional): measures the last draw again
-- (e2e_bridge.measureDraw). When the Chart now is another size than its
-- last measure (the window's edge dragged, no draw), it is measured again
-- and the map's step draws to it (resize.wantsRefit). Then the window read
-- (win: resize.windowPx) against the opening size, at the UI scale
-- (resize.noteScale). log(msg): where a stop of the follow is written.
-- Returns whether it laid out another size (the caller draws again).
function resize.follow(m, win, log, chartNow, remeasure)
	local st = m.resize
	if type(st) ~= "table" then return false end
	local last = measuredChart(m)
	local r = m.mapRects
	if last and chartNow and remeasure and r.draws == m.mapDraws then
		local okC, c = pcall(chartNow)
		if okC and type(c) == "table" and finite(c.w) and finite(c.h)
			and (math.abs(c.w - last.w) > resize.REMEASURE_PX or math.abs(c.h - last.h) > resize.REMEASURE_PX) then
			-- only a size that holds for STABLE polls (as the window's): a
			-- drag of the edge is not drawn again on every step
			local seen = st.chartSeen
			if seen and math.abs(seen.w - c.w) <= resize.REMEASURE_PX and math.abs(seen.h - c.h) <= resize.REMEASURE_PX then
				seen.n = seen.n + 1
			else
				st.chartSeen = { w = c.w, h = c.h, n = 1 }
				seen = st.chartSeen
			end
			if seen.n >= resize.STABLE then
				st.chartSeen = nil
				st.remeasures = (st.remeasures or 0) + 1
				pcall(remeasure)
			end
		else
			st.chartSeen = nil
		end
	end
	local scale = resize.noteScale(m)
	-- no UI scale from the opening's draw: the map stays at the size asked
	-- (as before BHP-48's fix); said once a window
	if not scale and st.scaleSkipped and not st.scaleSkipLogged and log then
		st.scaleSkipLogged = true
		local k = st.scaleSkip or {}
		pcall(log, string.format("resize: no UI scale, the opening's Chart %s x %s px is not 640 x 520 at one scale; the map is drawn at the size asked",
			tostring(k.w), tostring(k.h)))
	end
	local L, why = resize.observe(st, win, scale)
	if why == "failed" and log then pcall(log, "resize: back to the base size, " .. tostring(st.failed)) end
	if L then return resize.applyTo(m, L) end
	return false
end

-- The e2e's resize: lay out dw x dh as if the window were that much larger
-- (forced: the window is not read until off), or off: follow the window
-- again from the base size (forced off). Returns the layout to apply or nil.
function resize.force(st, dw, dh, off)
	if off then
		st.forced = nil
		st.pending = nil
		return section.resizeLayout(0, 0, geometry.BASE_WIDTH, geometry.BASE_HEIGHT)
	end
	local L = section.resizeLayout(dw or 0, dh or 0, geometry.BASE_WIDTH, geometry.BASE_HEIGHT)
	st.forced = { dw = L.dw, dh = L.dh }
	return L
end

-- What layoutrect answers: plain numbers. m (optional): the open
-- planner, for the size the map was last drawn at (drawn: resize.mapSize's
-- w, h, from and the size asked) and the draws made again to fit it.
function resize.read(st, m)
	if type(st) ~= "table" then return nil end
	local L = st.layout or {}
	local out = { dw = L.dw, dh = L.dh, mapW = L.mapW, mapH = L.mapH, sideH = L.sideH, underW = L.underW,
		windowW = L.windowW, base = st.base, scale = st.scale, window = st.window, reads = st.reads,
		applies = st.applies, forced = st.forced, failed = st.failed, echoes = st.echoes,
		-- the UI scale the map's size is measured at (the header), the
		-- Chart it came from, the measures that did not agree
		uiScale = st.uiScale, uiScaleAt = st.uiScaleAt, scaleSkipped = st.scaleSkipped, scaleSkip = st.scaleSkip,
		remeasures = st.remeasures,
		-- how much lower the map is drawn for the legend's second line
		legendExtra = st.legendExtra,
		pending = st.pending and { dw = st.pending.dw, dh = st.pending.dh, n = st.pending.n } or nil,
		step = section.RESIZE_STEP, poll = resize.POLL, stable = resize.STABLE }
	if type(m) == "table" then
		local d = m.mapPx
		out.drawn = type(d) == "table" and { w = d.w, h = d.h, from = d.from, askedW = d.askedW, askedH = d.askedH } or nil
		out.refits = m.mapRefits or 0
		out.refitRun = m.mapRefitRun or 0
		out.refitHeld = m.mapRefitHeld
		out.refitHolds = m.mapRefitHolds or 0
	end
	return out
end

return resize
