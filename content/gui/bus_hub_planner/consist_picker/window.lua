-- The consist picker: its window. Two screens in one window: the list of the
-- saved consists and those in service, to choose one from, and the editor that
-- puts one together of the vehicles on sale. Nothing is bought here.
--
-- The host gives what differs from mod to mod (M.make). The window shows what
-- was worked out on the main thread (at an opening, a press, a change the
-- host tells of): a recipe's body may run on another thread, and only draws.
local calc = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/calc.lua"
local catalog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/catalog.lua"
local confirm = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/confirm.lua"
local layout = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/layout.lua"
local store = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/store.lua"

local M = {}

M.WINDOW_ID = "hummer_bhp.consists"
M.DND_RES = "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/dnd_consist_car.res"

local LVM = "::/gui/line_vehicle_mgmt/icons/"
M.ICONS = {
	capacity = LVM .. "symbol_person.tga", topSpeed = LVM .. "symbol_speed.tga",
	length = LVM .. "relation_train_length.tga", price = "::/game_mechanics/notifications/gui/icons/symbol_dollar.tga",
	desc = LVM .. "sorting_bars_descending.tga", asc = LVM .. "sorting_bars_ascending.tga",
	edit = LVM .. "symbol_pencil_20.tga", copy = LVM .. "symbol_square_copy.tga",
	delete = LVM .. "symbol_trash_bin_20.tga", add = LVM .. "add.tga", less = LVM .. "minus.tga",
	grip = LVM .. "drag_vertical_20.tga", flip = LVM .. "symbol_arrows_left_right_12.tga",
	save = "::/gui/menu/icons/preset_save.tga", back = "::/gui/builtin/combobox/arrow_left.tga",
}
-- a column's word
local WORD = { capacity = "PICK_CAPACITY", topSpeed = "PICK_SPEED", length = "PICK_LENGTH", price = "PICK_PRICE" }
-- why one cannot be chosen or saved (calc.saveBlocked, calc.offRoad)
local NEED = { motor = "PICK_NEED_MOTOR", seats = "PICK_NEED_SEATS", name = "PICK_NEED_NAME", road = "PICK_OFF_ROAD" }
local UNKNOWN = "–"

-- the window up: { serial, windows }; nil: none
local shown = nil
local serial = 0
function M._reset()
	shown, serial = nil, 0
	confirm.close()
end

local function info(id) return catalog.car(id) end

-- The cars of a consist in order, those of one model that follow each other
-- as one: { { id, n, turned } }. sides: a turned one is another.
local function runs(c, sides)
	local out = {}
	for i, id in ipairs(c.models or {}) do
		local turned = type(c.reversed) == "table" and c.reversed[i] == true
		local last = out[#out]
		if last and last.id == id and (not sides or last.turned == turned) then
			last.n = last.n + 1
		else
			out[#out + 1] = { id = id, n = 1, turned = turned }
		end
	end
	return out
end
local function times(n) return n > 1 and " ×" .. string.format("%d", n) or "" end
local function carName(id) return info(id).name or tostring(id) end
local function namesOf(list, from)
	local out = {}
	for i = from or 1, #list do out[#out + 1] = carName(list[i].id) .. times(list[i].n) end
	return table.concat(out, " + ")
end

-- ctx: {
--   react, builtin, guard (call, wrap, shortError),
--   T(key, params): the texts: the PICK_* here, NO_TRAM_CONSIST, TIP_BUSY and
--     UI_ERROR,
--   text { width(s, px), fit(s, px, max), fonts(scale) }, money(n),
--   windows(): the game's window container,
--   log(key, msg, level, data),
--   host {
--     view(): what there is to choose from now, nil: nothing (no planner):
--       { saved (store.lua's list), savedRead, running = { { key, models,
--       reversed, groups, mu } }, onSale (running holds one on sale as none
--       is in service), note (the empty list's sentence), chosen (a key),
--       once (the content chosen without saving), blocked, can(key), year,
--       scale (the font's) },
--     print(): a text that is another when view's would be; no game call,
--     choose(key), chooseOnce(content): whether it is chosen now,
--     save(name, content, id): its id, or nil and why; remove(id): whether,
--     held(id): whether that saved one may not change now,
--     reread(): the saved ones read again; changed(): the host draws } }
-- A saved one's key is "saved:<id>", the one not saved "once", the others'
-- what the host gives.
function M.make(ctx)
	local react, builtin, guard, T, host = ctx.react, ctx.builtin, ctx.guard, ctx.T, ctx.host
	local V, H = builtin.type.Orientation.Vertical, builtin.type.Orientation.Horizontal
	local AUTOFIT, OFF = nil, nil
	pcall(function() AUTOFIT = builtin.type.ImageViewScaling.AutoFit end)
	pcall(function() OFF = builtin.type.ScrollBarPolicy.AlwaysOff end)
	local PRE = layout.PRE
	local S = {}
	-- the window's state while it is up:
	--   screen "pick" or "edit"; sel: the row's key; sort { pick, edit: { col,
	--   asc } }; rows, name, start, id, seq: the editor's; on, off, saleErr:
	--   the vehicles on sale; msg: a failure's text; h: the host's view;
	--   print; v: what is drawn
	local st = nil
	local redraw = nil

	--------------------------------------------------------------------
	-- what is drawn, worked out (main thread)
	--------------------------------------------------------------------
	local function speed(v)
		local ok, s = pcall(function() return api.util.formatSpeed(v) end)
		return ok and type(s) == "string" and s or string.format("%.0f km/h", v * 3.6)
	end
	local function metres(v)
		local ok, s = pcall(function() return api.util.formatLength(v, 0) end)
		return ok and type(s) == "string" and s or string.format("%.0f m", v)
	end
	-- a speed's number and its unit, which stands in the column's head
	local function parts(s)
		local n, unit = s:match("^([%d%.,]+)%s*(.*)$")
		return n or s, unit or ""
	end
	local function texts(t)
		return { t.capacity and string.format("%d", t.capacity) or UNKNOWN, t.topSpeed and speed(t.topSpeed) or UNKNOWN,
			t.length and metres(t.length) or UNKNOWN, t.price and ctx.money(t.price) or UNKNOWN }
	end
	local function cells(t)
		local out = texts(t)
		if t.topSpeed then out[2] = parts(out[2]) end
		return out
	end

	-- The pictures of a consist in room px, each high px: those that fit whole,
	-- and the first one always, made smaller for a car longer than the room.
	-- get: a car by its id.
	-- { { path, w, turned } } and the room taken; n: how many of it follow.
	local function strip(c, high, max, room, px, get)
		local out, used = {}, 0
		for _, r in ipairs(runs(c, true)) do
			local car = (get or info)(r.id)
			local n = r.n > 1 and "×" .. string.format("%d", r.n) or nil
			local rest = (#out > 0 and layout.PIC_GAP or 0) + (n and layout.PIC_GAP + ctx.text.width(n, px) or 0)
			local p = { path = car.icon, w = layout.picture(car.length, high, #out == 0 and math.min(max, room - rest) or max), turned = r.turned, n = n }
			local w = rest + p.w
			if used + w > room then break end
			used = used + w
			out[#out + 1] = p
		end
		return out, used
	end

	-- The rows' columns and their names cut to what is left
	local function laid(list, screen, F)
		local all = {}
		for i, r in ipairs(list) do all[i] = r.cells end
		local cols, room = layout.columns(screen, all, function(s) return ctx.text.width(s, F.body) end)
		for _, r in ipairs(list) do
			local left = room - (r.note and layout.TIGHT + ctx.text.width(r.note, F.annotation) or 0)
			local name, under = ctx.text.fit(r.name, F.body, left), r.under and ctx.text.fit(r.under, F.annotation, room)
			if name ~= r.name or under ~= r.under then
				r.tip = r.label and r.under and r.name .. "\n" .. r.under or r.under and r.name .. " " .. r.under or r.name
			end
			r.name, r.under, r.whole = name, under, r.name
		end
		return { rows = list, cols = cols, room = room }
	end

	local function pickRow(c, key, year, label)
		local row = { key = key, label = label ~= nil, sel = key == st.sel }
		if c.missing then
			row.name, row.note, row.gray, row.cells, row.strip = label, T("PICK_MISSING"), true, { UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN }, {}
			return row
		end
		local list = runs(c)
		row.name = label or namesOf({ list[1] })
		row.under = label and namesOf(list) or #list > 1 and "+ " .. namesOf(list, 2) or nil
		local t = calc.totals(c.models, info)
		row.cells, row.from = cells(t), 0
		for k, v in pairs(t) do row[k] = v end
		row.gray = calc.retired(c.models, info, year)
		row.note = row.gray and T("PICK_ENDED") or nil
		row.strip = strip(c, layout.PIC_H, layout.PIC_MAX.left, layout.STRIP.pick, st.F.annotation)
		return row
	end
	local function unitKey(u) return u.mu ~= "" and u.mu or u.file end
	local function unitName(r)
		if r.mu ~= "" then
			for _, u in ipairs(st.on) do if u.mu == r.mu then return u.name end end
		end
		return namesOf(runs(r))
	end

	-- A consist by its key as the window has it: content, name, saved
	local function find(key)
		local h = st.h
		for _, e in ipairs(h.saved) do if "saved:" .. e.id == key then return e, e.name, e end end
		for _, r in ipairs(h.running) do if r.key == key then return r, nil, nil end end
		if key == "once" and h.once then return h.once, nil, nil end
		return nil
	end

	-- What is wrong with a consist itself: calc.blocked's, "road"; nil: nothing
	local function wrong(c) return calc.blocked(c.models, info) or calc.offRoad(c.models, info) and "road" or nil end
	-- Why the consist cannot be chosen now: false: no reason to give
	local function cannotUse(c, key)
		if st.h.blocked then return T("TIP_BUSY") end
		if c.missing then return T("PICK_MISSING") end
		local why = wrong(c)
		if why then return T(NEED[why]) end
		if key ~= nil and not st.h.can(key) then return false end
		return nil
	end

	local function pickView(v)
		local h, sort = st.h, st.sort.pick
		local saved, running = {}, {}
		for i, e in ipairs(h.saved) do saved[i] = pickRow(e, "saved:" .. e.id, h.year, e.name) end
		for i, r in ipairs(h.running) do running[i] = pickRow(r, r.key, h.year) end
		v.lists = { laid(calc.sorted(saved, sort.col, sort.asc), "pick", st.F), laid(calc.sorted(running, sort.col, sort.asc), "pick", st.F) }
		v.lists[1].kind, v.lists[1].title, v.lists[1].new = "saved", T("PICK_SAVED"), true
		v.lists[1].note = #saved == 0 and T(h.savedRead and "PICK_NONE" or "PICK_UNREAD") or nil
		v.lists[2].kind, v.lists[2].title = h.onSale and "onsale" or "running", T(h.onSale and "PICK_ONSALE" or "PICK_RUNNING")
		v.lists[2].note = #running == 0 and h.note or nil
		local c, name, e = find(st.sel)
		if not c then return end
		local d = { cars = {}, missing = c.missing and T("PICK_MISSING") or nil }
		local list = c.missing and {} or runs(c)
		d.title = name or namesOf({ list[1] })
		d.sums = c.missing and { UNKNOWN, UNKNOWN, UNKNOWN, UNKNOWN } or texts(calc.totals(c.models, info))
		for i, r in ipairs(list) do
			d.cars[i] = { name = carName(r.id), n = "×" .. string.format("%d", r.n), strip = strip({ models = { r.id } },
				layout.PIC_H, layout.PIC_MAX.right, layout.PIC_MAX.right, st.F.annotation) }
		end
		d.noEdit = not e and T("PICK_EDIT_NO") or d.missing
		d.noCopy = d.missing
		d.noDelete = not e and T("PICK_DELETE_NO") or host.held(e.id) and T("TIP_BUSY") or nil
		d.noUse = cannotUse(c, st.sel)
		v.detail = d
	end

	local function editView(v)
		local sort = st.sort.edit
		local lists = { {}, {} }
		for _, u in ipairs(st.on) do
			local row = { key = unitKey(u), name = u.name, cells = cells(u), capacity = u.capacity, topSpeed = u.topSpeed, length = u.length,
				price = u.price, from = u.from, strip = strip(u, layout.PIC_H, layout.PIC_MAX.left, layout.STRIP.edit, st.F.annotation) }
			-- (an engine that did not read: among those that have one)
			local to = lists[u.engines == 0 and 2 or 1]
			to[#to + 1] = row
		end
		v.lists = {}
		for i, l in ipairs(lists) do
			-- a list with nothing in it is not shown, unless both have nothing
			if #l > 0 or i == 1 and #lists[2] == 0 then
				local x = laid(calc.sorted(l, sort.col, sort.asc), "edit", st.F)
				x.kind, x.title = i == 1 and "motors" or "trailers", T(i == 1 and "PICK_MOTORS" or "PICK_TRAILERS")
				x.note = #l == 0 and T("NO_TRAM_CONSIST") or nil
				v.lists[#v.lists + 1] = x
			end
		end
		local c = calc.content(st.rows)
		local d = { title = T("PICK_CONSIST"), cars = {}, sums = texts(calc.totals(c.models, info)) }
		for i, r in ipairs(st.rows) do
			d.cars[i] = { name = unitName(r), n = string.format("%d", r.n), many = r.n > 1,
				more = calc.canMore(r, info, st.h.year), strip = strip(r, layout.PIC_H, layout.PIC_MAX.right, layout.PIC_MAX.right, st.F.annotation) }
		end
		local why = wrong(c)
		d.warn = why and T(NEED[why]) or nil
		d.noUse = cannotUse(c)
		local noSave = calc.saveBlocked(c.models, info, st.name)
		d.noSave = not st.h.savedRead and T("PICK_UNREAD") or host.held(st.id) and T("TIP_BUSY") or noSave and T(NEED[noSave]) or nil
		v.detail = d
	end

	local function onSale()
		st.saleYear = st.h.year
		st.on, st.off, st.saleErr = catalog.sale(st.saleYear, catalog.depotTags())
	end

	-- The host's side read again and the picture made anew
	local function build()
		st.print = host.print()
		local h = host.view()
		if h == nil then
			st.v = nil
			return
		end
		st.h, st.F = h, ctx.text.fonts(h.scale)
		-- (the list needs no vehicles on sale)
		if st.screen == "edit" and h.year ~= st.saleYear then onSale() end
		if not find(st.sel) then
			st.sel = find(h.chosen) and h.chosen or nil
			for _, l in ipairs({ h.saved, h.running }) do
				local x = l[1]
				st.sel = st.sel or x and (x.id and "saved:" .. x.id or x.key)
			end
		end
		local v = { screen = st.screen }
		if st.screen == "pick" then pickView(v) else editView(v) end
		-- (the columns' names, with the speed's unit, as its cells have none)
		local _, unit = parts(speed(10))
		v.heads = {}
		for i, col in ipairs(layout.COLS) do
			v.heads[i] = T(WORD[col]) .. (col == "topSpeed" and unit ~= "" and " (" .. unit .. ")" or "")
		end
		v.sort, v.msg = st.sort[st.screen], st.msg
		local d = v.detail
		if d then
			local right = layout.right(st.screen)
			d.whole, d.title = d.title, ctx.text.fit(d.title, st.F.headline, right - 60)
			local count = 0
			for _, x in ipairs(d.cars) do count = math.max(count, ctx.text.width(x.n, st.F.body)) end
			d.count = layout.up(math.max(layout.COUNT, count))
			d.room = layout.carRoom(st.screen, d.count)
			-- (a long word at a large font: cut, its tooltip has it whole)
			d.words = {}
			for i, col in ipairs(layout.COLS) do
				d.words[i] = ctx.text.fit(T(WORD[col]), st.F.body, layout.sumRoom(st.screen, ctx.text.width(d.sums[i], st.F.body)))
			end
			for _, x in ipairs(d.cars) do x.whole, x.name = x.name, ctx.text.fit(x.name, st.F.body, d.room) end
		end
		st.v = v
	end
	local function show()
		build()
		if redraw then redraw() end
	end

	--------------------------------------------------------------------
	-- what the player does: each returns whether something changed, and why
	-- not. The buttons and the e2e's events call the same.
	--------------------------------------------------------------------
	local act = {}
	S.act = act

	function act.show(key)
		if st.screen ~= "pick" or not find(key) then return false, "key" end
		if st.sel == key then return false, "same" end
		st.sel, st.msg = key, nil
		return true
	end
	function act.sort(col)
		if not WORD[col] then return false, "column" end
		local s = st.sort[st.screen]
		st.sort[st.screen] = { col = col, asc = s.col == col and not s.asc }
		return true
	end
	local function edit(rows, name, id)
		st.screen, st.rows, st.name, st.start, st.id, st.msg = "edit", rows, name, name, id, nil
		st.seq = st.seq + 1
		-- (a depot built since the window opened has tags of its own)
		onSale()
		return true
	end
	function act.new()
		if st.screen ~= "pick" then return false, "screen" end
		return edit({}, "", nil)
	end
	function act.edit()
		local c, name, e = find(st.sel)
		if st.screen ~= "pick" or not e then return false, "saved" end
		if c.missing then return false, "missing" end
		return edit(calc.rows(c), name, e.id)
	end
	function act.copy()
		local c, name = find(st.sel)
		if st.screen ~= "pick" or not c then return false, "key" end
		if c.missing then return false, "missing" end
		return edit(calc.rows(c), name or "", nil)
	end
	function act.back()
		if st.screen ~= "edit" then return false, "screen" end
		st.screen, st.rows, st.id, st.msg = "pick", nil, nil, nil
		return true
	end
	function act.add(key)
		if st.screen ~= "edit" then return false, "screen" end
		for _, u in ipairs(st.on) do
			if unitKey(u) == key then return calc.add(st.rows, u) end
		end
		return false, "key"
	end
	local function onRow(fn)
		return function(i, ...)
			if st.screen ~= "edit" then return false, "screen" end
			if not st.rows[i] then return false, "row" end
			return fn(i, ...)
		end
	end
	act.more = onRow(function(i)
		if not calc.canMore(st.rows[i], info, st.h.year) then return false, "ended" end
		return calc.more(st.rows, i)
	end)
	act.less = onRow(function(i) return calc.less(st.rows, i) end)
	act.flip = onRow(function(i) return calc.flip(st.rows, i) end)
	act.move = onRow(function(i, to, before) return calc.move(st.rows, i, to, before) end)
	-- The name as it is typed; start: the field is to show it
	function act.name(s, start)
		if st.screen ~= "edit" then return false, "screen" end
		st.name = tostring(s or "")
		if start then st.start = st.name end
		return true
	end
	function act.save()
		if st.screen ~= "edit" then return false, "screen" end
		local c = calc.content(st.rows)
		if host.held(st.id) then return false, "busy" end
		local why = calc.saveBlocked(c.models, info, st.name)
		if why then return false, why end
		local id
		id, why = host.save(st.name, c, st.id)
		if id == nil then
			st.msg = T(why == "busy" and "TIP_BUSY" or (why == "unread" or why == "version") and "PICK_UNREAD" or "PICK_SAVE_FAILED")
			return false, why
		end
		act.back()
		st.sel = "saved:" .. id
		host.changed()
		return true
	end
	-- Chooses the one shown and closes the window. In the editor: the saved one
	-- it came from when nothing was changed, else this one without saving.
	function act.use()
		local ok
		if st.screen == "pick" then
			local c = find(st.sel)
			if not c then return false, "key" end
			if cannotUse(c, st.sel) ~= nil then return false, "refused" end
			ok = host.choose(st.sel) or st.h.chosen == st.sel
		else
			local c = calc.content(st.rows)
			if cannotUse(c) ~= nil then return false, "refused" end
			local key = st.id and "saved:" .. st.id
			local before, name = find(key)
			if before and name == st.name and not before.missing and calc.print(before) == calc.print(c) then
				ok = host.choose(key) or st.h.chosen == key
			else
				ok = host.chooseOnce(c)
			end
		end
		if not ok then return false, "refused" end
		host.changed()
		S.close()
		return true
	end
	-- Asks; act.answer(true) deletes
	function act.delete()
		local _, name, e = find(st.sel)
		if st.screen ~= "pick" or not e then return false, "saved" end
		if host.held(e.id) then return false, "busy" end
		local ok = guard.call("ask to delete a consist", confirm.open, shown.windows, { title = T("PICK_ASK_TITLE"),
			text = T("PICK_ASK_TEXT", { name = name }), cancel = T("PICK_CANCEL"), ok = T("PICK_DELETE") },
			guard.wrap("delete a consist", function()
				if not st then return end
				-- (something may have begun since the question)
				local gone, why = host.remove(e.id)
				st.msg = not gone and why ~= "gone" and T(why == "busy" and "TIP_BUSY" or "PICK_DELETE_FAILED") or nil
				host.changed()
				show()
			end))
		if not ok then st.msg = T("PICK_DELETE_FAILED") end
		return ok, not ok and "dialog" or nil
	end
	function act.answer(yes) return confirm.press(yes) end

	-- An action, and the window drawn after it
	function S.run(op, ...)
		if not st or not st.h then return false, "closed" end
		if not act[op] then return false, "op" end
		local changed, why = act[op](...)
		if st then show() end
		return changed, why
	end
	local function press(op, a, b, c)
		return guard.wrap("consist window " .. op, function() S.run(op, a, b, c) end)
	end

	--------------------------------------------------------------------
	-- drawing
	--------------------------------------------------------------------
	local function cls(...) return PRE .. table.concat({ ... }, ", " .. PRE) end
	local function hbox(list) return builtin.BoxLayout{ orientation = H, children = list } end
	local function vbox(list) return builtin.BoxLayout{ orientation = V, children = list } end
	local function text(s, class) return builtin.TextView{ meta = { class = cls("text") .. ", " .. class }, text = s } end
	local BODY, NOTE, HEAD = "font-scale-body", cls("note") .. ", font-scale-annotation", "font-scale-headline"
	local function icon(name, class) return builtin.ImageView{ meta = { class = cls(class or "icon") }, path = M.ICONS[name], scaling = AUTOFIT } end
	local function space() return builtin.Component{ meta = { class = cls("space") }, layout = hbox({}) } end

	-- why: nil: it can be pressed; false: not, and no reason is given (base's
	-- disabled one has no tooltip); a text: not, the tooltip says why
	local function button(class, content, tip, why, onClick)
		local meta = { class = class .. (why ~= nil and ", disabled" or ""), tooltip = why or tip }
		if why == false then meta.enabled, meta.tooltip = false, nil end
		if why ~= nil then onClick = function() end end
		return builtin.Button{ meta = meta, content = content, onClick = onClick }
	end
	local function iconButton(kind, name, tip, why, onClick)
		return button(cls(kind) .. ", secondary", icon(name), tip, why, onClick)
	end

	local function pictures(list, class)
		local out = {}
		for _, p in ipairs(list) do
			if p.path then
				out[#out + 1] = builtin.ImageView{ meta = { class = cls("pic") .. ", " .. (class or cls("pic")) .. string.format("%d", p.w) }, path = p.path,
					flippedHorizontally = p.turned, scaling = AUTOFIT }
			end
			if p.n then out[#out + 1] = text(p.n, "font-scale-annotation") end
		end
		return out
	end
	local function stripBox(list, width)
		return builtin.Component{ meta = { class = cls("strip") .. ", " .. layout.w(width) }, layout = hbox(pictures(list)) }
	end
	-- For the host's button, drawn by the host's recipe (no game call here): a
	-- consist's pictures high px (class: that of a picture's width) in room,
	-- and the room they take
	function S.pictures(c, high, class, room, scale)
		local list, used = strip(c, high, layout.PIC_MAX.left, room, ctx.text.fonts(scale).annotation, catalog.known)
		return pictures(list, class), used
	end

	local function section(title, whole, width, children)
		return builtin.Component{ meta = { class = cls("section") .. ", " .. layout.w(width) }, layout = vbox({
			builtin.Component{ meta = { tooltip = whole ~= title and whole or nil }, layout = hbox({
				text(title, HEAD .. ", " .. cls("title")),
				builtin.ImageView{ meta = { class = cls("decor") }, path = "::/gui/entity_window/design/window_card_heading_decor.tga" } }) },
			builtin.Component{ meta = { class = cls("card") .. ", " .. layout.w(width) }, layout = vbox(children) } }) }
	end

	local function headRow(v, l)
		local kids = { builtin.Component{ meta = { class = layout.w(layout.STRIP[v.screen]) }, layout = hbox({}) },
			builtin.Component{ meta = { class = layout.w(l.room) }, layout = hbox({}) } }
		for i, col in ipairs(layout.COLS) do
			local on = v.sort.col == col
			kids[#kids + 1] = builtin.Button{ meta = { class = cls("head"), tooltip = v.heads[i] }, onClick = press("sort", col),
				content = builtin.Component{ meta = { class = layout.w(l.cols[i]) }, layout = hbox(on
					and { space(), icon(v.sort.asc and "asc" or "desc", "sorticon"), icon(col) } or { space(), icon(col) }) } }
		end
		if v.screen == "edit" then kids[#kids + 1] = builtin.Component{ meta = { class = layout.w(layout.SMALL) }, layout = hbox({}) } end
		return builtin.Component{ meta = { class = cls("line", "headline") }, layout = hbox(kids) }
	end

	local function rowKids(v, l, r)
		local off = r.gray and ", " .. cls("off") or ""
		local first = { text(r.name, BODY .. off) }
		if r.note then first[2] = text(r.note, NOTE) end
		local lines = { builtin.Component{ meta = { class = cls("name") }, layout = hbox(first) } }
		if r.under then lines[2] = text(r.under, NOTE) end
		local kids = { stripBox(r.strip, layout.STRIP[v.screen]),
			builtin.Component{ meta = { class = cls("names") .. ", " .. layout.w(l.room) }, layout = vbox(lines) } }
		for i, s in ipairs(r.cells) do kids[#kids + 1] = text(s, cls("cell") .. ", " .. layout.w(l.cols[i]) .. ", " .. BODY .. off) end
		return kids
	end
	local function list(v, l)
		local rows = {}
		for i, r in ipairs(l.rows) do
			local kids = rowKids(v, l, r)
			if v.screen == "edit" then
				kids[#kids + 1] = iconButton("small", "add", T("PICK_ADD"), nil, press("add", r.key))
				rows[i] = builtin.Component{ meta = { class = cls("row"), tooltip = r.tip, localKey = r.key }, layout = hbox(kids) }
			else
				rows[i] = builtin.Button{ meta = { class = cls("row") .. (r.sel and ", " .. cls("on") or ""), tooltip = r.tip, localKey = r.key },
					content = builtin.Component{ meta = { class = cls("line") .. (r.gray and ", " .. cls("gray") or "") }, layout = hbox(kids) },
					onClick = press("show", r.key) }
			end
		end
		local out = {}
		if #rows > 0 then
			out[1] = headRow(v, l)
			out[2] = builtin.ScrollArea{ meta = { class = cls("list") .. ", " .. layout.w(layout.LEFT[v.screen]) },
				content = builtin.Component{ layout = vbox(rows) }, horizontalPolicy = OFF }
		end
		if l.note then out[#out + 1] = builtin.Component{ meta = { class = cls("line", "empty") }, layout = hbox({ text(l.note, NOTE) }) } end
		if l.new then
			out[#out + 1] = builtin.Component{ meta = { class = cls("new") }, layout = hbox({ button(cls("btn") .. ", secondary",
				builtin.Component{ layout = hbox({ icon("add"), text(T("PICK_NEW"), BODY) }) }, nil, nil, press("new")) }) }
		end
		return section(l.title, l.title, layout.LEFT[v.screen], out)
	end

	-- the row a car is dragged from, among a drag's items; nil: not ours
	local function dragged(items)
		local out = nil
		pcall(function()
			for i = 1, #items do
				local d = items[i].data
				if d.hummerConsist == true then out = d.row end
			end
		end)
		return out
	end
	local function dragging()
		local ok, n = pcall(function() return #api.gui.dnd.getAllTransferData() end)
		return ok and type(n) == "number" and n > 0
	end
	-- A row of the editor, dragged onto another to go there: as base's line
	-- manager's stop rows. q: { i, make(ref) }
	local CarRow = react.RegisterRecipe("ConsistPickerCar", function(q)
		local taken, over, before = react.useState(false), react.useState(false), react.useState(false)
		local ref = react.useNodeRef()
		-- (the end of a drag dropped elsewhere comes to no row)
		if taken:old() or over:old() then
			react.onStep(guard.wrap("step ConsistPickerCar", function()
				if not dragging() then
					taken:set(false)
					over:set(false)
				end
			end))
		end
		react.onDragAndDrop({
			grab = guard.wrap("grab ConsistPickerCar", function()
				local ok, item = pcall(function() return api.gui.DataTransferItem.new(M.DND_RES, { hummerConsist = true, row = q.i }) end)
				if not ok or item == nil then
					ctx.log("picker:drag", "a car's row cannot be dragged: " .. tostring(item), "warn", { what = "making the drag's item", got = tostring(item) })
					return nil
				end
				taken:set(true)
				return { item }, nil, ref
			end),
			filter = function(_, data)
				local ok, ours = pcall(function() return data.hummerConsist == true end)
				return ok and ours
			end,
			enter = guard.wrap("enter ConsistPickerCar", function(c)
				local from = dragged(c.getAllItems())
				if from then
					over:set(true)
					if from ~= q.i then before:set(from > q.i) end
				end
				return false
			end, false),
			exit = guard.wrap("exit ConsistPickerCar", function()
				over:set(false)
				return false
			end, false),
			drop = guard.wrap("drop ConsistPickerCar", function(c)
				over:set(false)
				taken:set(false)
				local from = dragged(c.getAllItems())
				if not from then return false end
				S.run("move", from, q.i, from > q.i)
				return true
			end, false),
		})
		local ok, out = guard.call("render ConsistPickerCar", function()
			return builtin.FloatingLayout{ meta = { class = cls("float") }, children = {
				builtin.FloatingLayoutChild{ h = -1, v = -1, item = q.make(ref, taken:old()) },
				builtin.FloatingLayoutChild{ h = -1, v = before:old() and 0 or 1, item = builtin.Component{
					meta = { class = over:old() and cls("guide", "guideon") or cls("guide") }, mouseTransparent = true, layout = hbox({}) } },
			} }
		end)
		return ok and out or vbox({ text(T("UI_ERROR", { why = guard.shortError(out) }), BODY) })
	end)

	local function carRow(v, d, i, x)
		local cut = x.whole ~= x.name and x.whole or nil
		local function kids()
			local out = { stripBox(x.strip, layout.PIC_MAX.right),
				builtin.TextView{ meta = { class = cls("text") .. ", " .. BODY .. ", " .. layout.w(d.room), tooltip = cut }, text = x.name } }
			if v.screen == "pick" then
				out[3] = text(x.n, cls("cell") .. ", " .. layout.w(d.count) .. ", " .. BODY)
				return out
			end
			table.insert(out, 1, builtin.ImageView{ meta = { class = cls("grip"), tooltip = T("PICK_DRAG") }, path = M.ICONS.grip, scaling = AUTOFIT })
			out[#out + 1] = iconButton("small", "flip", T("PICK_FLIP"), nil, press("flip", i))
			out[#out + 1] = iconButton("small", x.many and "less" or "delete", T(x.many and "PICK_LESS" or "PICK_DROP"), nil, press("less", i))
			out[#out + 1] = text(x.n, cls("count") .. ", " .. layout.w(d.count) .. ", " .. BODY)
			local ended = nil
			if not x.more then ended = T("PICK_ENDED") end
			out[#out + 1] = iconButton("small", "add", T("PICK_MORE"), ended, press("more", i))
			return out
		end
		if v.screen == "pick" then return builtin.Component{ meta = { class = cls("row") }, layout = hbox(kids()) } end
		return CarRow{ i = i, make = function(ref, taken)
			return builtin.Component(react.ref(ref), { meta = { class = cls("row") .. (taken and ", " .. cls("taken") or "") }, layout = hbox(kids()) })
		end }
	end

	local function sums(v, d, out)
		out[#out + 1] = builtin.Component{ meta = { class = cls("sep") .. ", " .. layout.w(layout.right(v.screen)) }, layout = hbox({}) }
		for i, col in ipairs(layout.COLS) do
			out[#out + 1] = builtin.Component{ meta = { class = cls("sum"), tooltip = d.words[i] ~= T(WORD[col]) and T(WORD[col]) or nil }, layout = hbox({
				icon(col), text(d.words[i], BODY), space(), text(d.sums[i], BODY) }) }
		end
	end
	local function useButton(d, class)
		return button(cls("btn", class) .. ", primary", text(T("PICK_USE"), BODY), nil, d.noUse, press("use"))
	end

	local function detail(v)
		local d = v.detail
		if not d then return {} end
		local width = layout.right(v.screen)
		local card, cars = {}, {}
		if v.screen == "edit" then
			local seq = st.seq
			-- (one that comes after its editor is gone does nothing)
			local function typed(name, fn)
				return guard.wrap(name, function(s) if st and st.seq == seq and st.screen == "edit" then fn(s) end end)
			end
			card[1] = builtin.Component{ meta = { class = cls("namerow") }, layout = hbox({ builtin.TextInputField{
				meta = { class = BODY .. ", no-clear-button, " .. cls("field"), localKey = "name" .. string.format("%d", seq) }, value = st.start, placeholderText = T("PICK_NAME"),
				-- kept at each key: a press on "Save" may come before the field
				-- gives its value up. Drawn again only when that button changes
				onTyping = typed("type a consist's name", function(s)
					local was = d.noSave
					act.name(s)
					build()
					if st.v and st.v.detail.noSave ~= was and redraw then redraw() end
				end),
				onValueChange = typed("name a consist", function(s) S.run("name", s, true) end),
				onCancel = typed("put a consist's name back", function() S.run("name", st.start, true) end),
				acceptOnFocusLoss = true, deselectOnFocusLost = false,
				-- (a name taken over from the host's old list can be longer: the
				-- field must not cut it)
				maxLength = math.max(store.NAME_MAX, #st.start) } }) }
		end
		for i, x in ipairs(d.cars) do cars[i] = carRow(v, d, i, x) end
		if d.missing then cars[1] = builtin.Component{ meta = { class = cls("row") }, layout = hbox({ text(d.missing, NOTE) }) } end
		if #cars > 0 then
			card[#card + 1] = builtin.ScrollArea{ meta = { class = cls("list") .. ", " .. layout.w(width) },
				content = builtin.Component{ layout = vbox(cars) }, horizontalPolicy = OFF }
		end
		sums(v, d, card)
		local out = { section(d.title, d.whole, width, card) }
		local function warn(s) out[#out + 1] = builtin.TextView{ meta = { class = cls("warn") .. ", " .. layout.w(width - 8) .. ", " .. BODY }, text = s } end
		local function buttons(list) out[#out + 1] = builtin.Component{ meta = { class = cls("buttons") }, layout = hbox(list) } end
		if v.screen == "pick" then
			buttons({ iconButton("btn", "edit", T("PICK_EDIT"), d.noEdit, press("edit")), iconButton("btn", "copy", T("PICK_COPY"), d.noCopy, press("copy")),
				iconButton("btn", "delete", T("PICK_DELETE"), d.noDelete, press("delete")) })
			if v.msg then warn(v.msg) end
			buttons({ useButton(d, "wide") })
		else
			if d.warn then warn(d.warn) end
			if v.msg then warn(v.msg) end
			buttons({ space(), iconButton("btn", "back", T("PICK_BACK"), nil, press("back")), iconButton("btn", "save", T("PICK_SAVE"), d.noSave, press("save")), useButton(d) })
		end
		return out
	end

	local Content = react.RegisterRecipe("ConsistPicker", function(p)
		local rev = react.useState(0)
		redraw = function() rev:set(rev:old() + 1) end
		-- what is not a press here: another year, a purchase that begins or
		-- ends, the list read again. A step may run on another thread, where
		-- some of the game's calls end the game (a log line makes one): it only
		-- compares, the reading is a join's, on the main thread
		local function changed() return st and host.print() ~= st.print end
		react.onStepTimer(guard.wrap("step ConsistPicker", function()
			if not changed() then return end
			react.enqueueJoin(guard.wrap("read ConsistPicker", function()
				-- (an earlier join may have read it)
				if changed() then show() end
			end), "ConsistPicker:read")
		end), 0.25, false)
		-- taken away from outside (another mod, the game): no onClose comes
		react.onUnmount(guard.wrap("unmount ConsistPicker", function()
			if shown and shown.serial == p.serial then
				shown, st, redraw = nil, nil, nil
				-- (the question taken away is a call to the game's windows)
				react.enqueueJoin(guard.wrap("close the question of ConsistPicker", function()
					if not shown then confirm.close() end
				end), "ConsistPicker:ask")
			end
		end))
		local ok, out = guard.call("render ConsistPicker", function()
			local v = st and st.v
			if not v then return vbox({}) end
			local left = {}
			for i, l in ipairs(v.lists) do left[i] = list(v, l) end
			return hbox({ builtin.Component{ meta = { class = cls("left"), localKey = v.screen .. "-left" }, layout = vbox(left) },
				builtin.Component{ meta = { class = cls("right") .. ", " .. layout.w(layout.right(v.screen)), localKey = v.screen .. "-right" }, layout = vbox(detail(v)) } })
		end)
		return ok and out or vbox({ text(T("UI_ERROR", { why = guard.shortError(out) }), BODY) })
	end)

	local Window
	Window = react.RegisterWrapperRecipe("ConsistPickerWindow", builtin.Window, function(p)
		return builtin.Window{ meta = { class = cls("window") }, id = M.WINDOW_ID, title = T("PICK_TITLE"), closable = true, movable = true,
			onClose = guard.wrap("close ConsistPicker", function() S.close() end), content = vbox({ Content{ serial = p.serial } }),
			initialX = 0.5, initialY = 0.5, autoFocusOnBecomingVisible = true }
	end)
	S.Window = Window

	--------------------------------------------------------------------
	-- up and down (main thread)
	--------------------------------------------------------------------
	function S.isOpen() return shown ~= nil end

	function S.close()
		local w = shown
		shown, st, redraw = nil, nil, nil
		confirm.close()
		if not w then return false end
		guard.call("close the consist window", function() w.windows.removeAllWindows(Window) end)
		return true
	end

	-- In front when it is up already, as it was. Returns whether it is up.
	function S.open()
		local ok = guard.call("open the consist window", function()
			local windows = ctx.windows()
			if not shown then
				host.reread()
				st = { screen = "pick", sort = { pick = { col = "capacity" }, edit = { col = "capacity" } }, seq = 0, on = {}, off = {} }
				build()
				serial = serial + 1
				shown = { serial = serial, windows = windows }
				windows.addSingletonWindow(Window, { serial = serial })
			end
			windows.moveSingletonWindowToFront(Window)
		end)
		if not ok then shown, st = nil, nil end
		return ok
	end

	-- What the window shows and why, as plain data (the e2e's)
	function S.look()
		local out = { open = shown ~= nil }
		if not st or not st.v then return out end
		local v, h, d = st.v, st.h, st.v.detail
		out.screen, out.sel, out.chosen, out.once = v.screen, st.sel, h.chosen, h.once ~= nil
		out.saved, out.savedRead, out.sort, out.asc = #h.saved, h.savedRead, v.sort.col, v.sort.asc == true
		out.msg, out.ask = v.msg, confirm.shown() ~= nil
		out.lists = {}
		for i, l in ipairs(v.lists) do
			local rows = {}
			for k, r in ipairs(l.rows) do
				rows[k] = { key = r.key, name = r.whole, under = r.under, note = r.note, cells = table.concat(r.cells, " | "), cut = r.tip ~= nil }
			end
			out.lists[i] = { kind = l.kind, note = l.note, rows = rows }
		end
		if v.screen == "edit" then
			-- the vehicles not in the editor's lists, and why (calc.notOnSale)
			out.onSale, out.saleErr, out.left = #st.on, st.saleErr, {}
			for i, u in ipairs(st.off) do out.left[i] = { file = u.file, name = u.name, why = u.why } end
		end
		if d then
			local function can(why) if why == nil then return "yes" end return why or "no" end
			out.can = { use = can(d.noUse) }
			if v.screen == "pick" then
				out.can.edit, out.can.copy, out.can.delete = can(d.noEdit), can(d.noCopy), can(d.noDelete)
			else
				out.can.save = can(d.noSave)
				local rows = {}
				for i, r in ipairs(st.rows) do
					rows[i] = { name = d.cars[i].whole, n = r.n, models = r.models, reversed = r.reversed, mu = r.mu, more = d.cars[i].more }
				end
				out.edit = { id = st.id, name = st.name, print = calc.print(calc.content(st.rows)), rows = rows, warn = d.warn }
			end
			out.sums = table.concat(d.sums, " | ")
		end
		return out
	end

	return S
end

return M
