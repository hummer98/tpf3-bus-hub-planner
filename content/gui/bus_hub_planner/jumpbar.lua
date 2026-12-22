-- Bus Hub Planner: the "Open the planner" button in the action bar at the
-- foot of base's line, vehicle and station windows (the bar of the line
-- window's "Manage Line", the vehicle window's Sell, the station window's
-- Configure: entity_window_util.ActionButtonBar), beside base's buttons.
-- bhp_jump_bar.res.lua installs it, bhp_jump.script.lua's plugins say
-- which window a bar is of; the button's press is jump.press.
--
-- The bar is wrapped, not replaced: a wrapper recipe around the recipe in
-- the field, whose body makes the bar below with react.CallOriginalRecipe
-- (with a button more in its params). Another mod's wrap made before this
-- one stacks below it; a replacement of the bar would break such wraps
-- (react keeps one replacement a recipe, and a wrapper must give back a
-- node of the recipe it wraps). A wrap another mod puts in the field after
-- this one is what the windows call: this mod's call is not run (that wrap
-- makes this one's node with react.CallOriginalRecipe) or runs outside the
-- window's body (later, in that wrap's body), so no bar takes the note and
-- the button stays under the title (nothing fails).
--
-- Which entity a bar is of: its params do not say. A window's content
-- recipe calls the plugins of its extension point (they are given the
-- entityId) and then, in the same run of its body, the bar. The plugin's
-- call notes the window (jumpbar.note: kind, entity, the recipe whose body
-- runs and its context); the bar's call takes the note (jumpbar.take) when
-- it is of that same body and base's buttons in the bar are of that kind
-- of window (their tags), and puts the button into the params before the
-- bar's node is made. The button, its entity with it, is then in the
-- bar's own params: a bar drawn again alone keeps it. Every bar's call
-- takes the note away, so a note never reaches a later window's bar.
-- The call is caught by this mod's own replacement of its wrapper
-- (react's ReplaceRecipe, before the UI starts): it runs while the window's
-- body runs, not later when the bar's node is drawn.
--
-- The button reads whether it is shown itself (jumpbar.useAnswer, the
-- plugin's read: a join, again each jump.READ_SECONDS), so a line that
-- becomes one the planner works with gets it without the window drawn
-- again; while the answer is no, it draws nothing.
-- What does not work out leaves base's bar as it was: a failure in the
-- wrap's call or body makes the bar below with the params as they came
-- (one log line, guard), and a window whose bar got no button keeps the
-- button under its title (the plugin draws it there when no bar took its
-- note). When another mod replaced the bar below, the wrap steps aside
-- for that bar (the wrap would make base's in its place).
local jumpbar = {}

local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"

-- the button's tag (base's buttons have one each; another wrap can tell it)
jumpbar.TAG_PREFIX = "hummer_bus_hub_planner.jump."
function jumpbar.tagOf(kind) return jumpbar.TAG_PREFIX .. tostring(kind) end
-- the key of the note in the params the plugin's recipe is given
jumpbar.SLOT = "hummer_bus_hub_planner.jumpSlot"
-- the kind of window a bar is of, by the tags of base's buttons in it
-- (line.tl entityWindow.line.manageLine, vehicle.tl entityWindow.vehicle.*,
-- station_group.tl entityWindow.stationGroup.configure; 40444 and 40464)
jumpbar.KIND_TAGS = {
	{ "entityWindow.line.", "line" },
	{ "entityWindow.vehicle.", "vehicle" },
	{ "entityWindow.stationGroup.", "station" },
}
-- the room of a bar for the primary buttons (base's InnerCardWidth, as
-- section.JUMP_ROOM), and what a bar's button takes beside its text: the
-- padding (4 + 4), the icon (24 high less the padding) and the space after
-- it (entity_window_util.css.lua: R::ActionButtonBar Button), and the space
-- between two buttons
jumpbar.ROOM = 400
jumpbar.BUTTON_EXTRA = 4 + 4 + 16 + 4
jumpbar.BUTTON_GAP = 4
-- a secondary (an icon button: its padding and icon), and a custom
-- secondary: the line window's reservation priority, three toggles of an
-- icon each (line.tl LineReservationPriority; padding 4, the bar's 24
-- high). An estimate: its icons are drawn at their own size, not fitted
jumpbar.ICON_BUTTON = 4 + 4 + 16
jumpbar.CUSTOM_SECONDARY = 3 * (4 + 4 + 16)
-- the bars kept for the e2e's jumpshow (the newest)
jumpbar.BARS_MAX = 20

local function pack(...)
	return { n = select("#", ...), ... }
end
-- t[i], ..., t[j], nils included (not table.unpack: in the game's GUI Lua
-- it ignores i and j, guard.lua)
local function unpackRange(t, i, j)
	if i > j then return end
	return t[i], unpackRange(t, i + 1, j)
end
jumpbar.pack, jumpbar.unpackRange = pack, unpackRange

local function guard() return require(P .. "guard.lua") end
local function jumpMod() return require(P .. "jump.lua") end
local function trace() return require(P .. "trace.lua") end

-- The game's react and the bar's module, replaceable for the unit tests.
jumpbar.env = {
	react = function() return ug_require "::/gui/main/react.lua" end,
	builtin = function() return ug_require "::/gui/main/builtin.lua" end,
	ewu = function() return ug_require "::/gui/entity_window/entity_window_util.tl" end,
	-- the recipe whose body runs now, and its context (both in react.lua of
	-- 40444 and 40464; nil where a build has not one)
	recipeId = function()
		local r = jumpbar.env.react()
		if type(r.getCurrentRecipeId) ~= "function" then return nil end
		return r.getCurrentRecipeId()
	end,
	ctx = function()
		local r = jumpbar.env.react()
		if type(r.getCallingRecipeCtx) ~= "function" then return nil end
		return r.getCallingRecipeCtx()
	end,
	-- its name, for the record only
	recipeName = function()
		local r = jumpbar.env.react()
		if type(r.getCurrentRecipeName) ~= "function" then return nil end
		return r.getCurrentRecipeName()
	end,
	-- whether another mod replaced recipe fn (react's replacement table;
	-- read only)
	replaced = function(fn)
		local r = jumpbar.env.react()
		local id = r.GetRecipeId and r.GetRecipeId(fn) or nil
		local t = id ~= nil and type(_react) == "table" and type(_react.recipeReplace) == "table" and _react.recipeReplace or nil
		return t ~= nil and t[id] ~= nil
	end,
	text = function() return require(P .. "model.lua").T("BHP_OPEN") end,
	textWidth = function(s, px) return require(P .. "section.lua").textWidth(s, px) end,
	-- base's body text at the font setting large (section.FONT_SCALES): a
	-- bar that fits at large fits at every setting
	bodyPx = function() return require(P .. "section.lua").FONT_SCALES.large.body end,
}

local function safe(fn, ...)
	local ok, r = pcall(fn, ...)
	if ok then return r end
	return nil
end

------------------------------------------------------------------------
-- the params of a bar (pure)
------------------------------------------------------------------------

-- The tags of a bar's buttons, primary first, in order (strings only).
function jumpbar.tagsOf(params)
	local out = {}
	if type(params) ~= "table" then return out end
	for _, key in ipairs({ "primaryButtons", "secondaryButtons" }) do
		local list = params[key]
		if type(list) == "table" then
			for _, b in ipairs(list) do
				if type(b) == "table" and type(b.tag) == "string" then out[#out + 1] = b.tag end
			end
		end
	end
	return out
end

-- The kind of window ("line", "vehicle", "station") base's tags say, nil
-- for any other bar (a town, an industry, a depot) or one of two kinds.
function jumpbar.kindOf(tags)
	local kind = nil
	for _, t in ipairs(tags or {}) do
		if t:sub(1, #jumpbar.TAG_PREFIX) ~= jumpbar.TAG_PREFIX then
			for _, kt in ipairs(jumpbar.KIND_TAGS) do
				if t:sub(1, #kt[1]) == kt[1] then
					if kind ~= nil and kind ~= kt[2] then return nil end
					kind = kt[2]
				end
			end
		end
	end
	return kind
end

-- Whether the bar has a button of tag.
function jumpbar.has(params, tag)
	for _, t in ipairs(jumpbar.tagsOf(params)) do
		if t == tag then return true end
	end
	return false
end

-- params with entry added at the end of its primary or secondary buttons
-- (where): a copy, base's buttons kept in their order; params itself when
-- there is no entry, params is no table or has a button of entry's tag
-- already. params and its lists are not changed.
function jumpbar.withButton(params, entry, where)
	if type(params) ~= "table" or type(entry) ~= "table" then return params end
	if entry.tag ~= nil and jumpbar.has(params, entry.tag) then return params end
	local key = where == "primary" and "primaryButtons" or "secondaryButtons"
	local copy = {}
	for k, v in pairs(params) do copy[k] = v end
	local list = {}
	if type(params[key]) == "table" then
		for i, b in ipairs(params[key]) do list[i] = b end
	end
	list[#list + 1] = entry
	copy[key] = list
	return copy
end

-- params without this mod's buttons: a copy, or params itself when it has
-- none (or is no table).
function jumpbar.without(params)
	if type(params) ~= "table" then return params end
	local copy, changed = nil, false
	for _, key in ipairs({ "primaryButtons", "secondaryButtons" }) do
		local list = params[key]
		if type(list) == "table" then
			local kept = {}
			for _, b in ipairs(list) do
				if type(b) == "table" and type(b.tag) == "string" and b.tag:sub(1, #jumpbar.TAG_PREFIX) == jumpbar.TAG_PREFIX then
					changed = true
				else
					kept[#kept + 1] = b
				end
			end
			copy = copy or {}
			copy[key] = kept
		end
	end
	if not changed then return params end
	for k, v in pairs(params) do
		if copy[k] == nil then copy[k] = v end
	end
	return copy
end

-- Where the button goes: "primary" (icon and text) or "secondary" (icon,
-- the text as its tooltip). The vehicle window's bar has a primary and up
-- to seven secondaries: secondary there. The line and station windows'
-- have one primary: primary when that, the button and base's secondaries
-- fit in the room at the largest font, else secondary (estimated widths; a
-- primary with no text, a custom one, counts as an icon). The line
-- window's secondary is its reservation priority, there when the engine
-- says the line supports reservations (line.tl
-- lineSupportsReservationState): not for a bus line (none in the bar of a
-- bus line's window), not known for a tram line, so counted when given.
function jumpbar.placement(kind, params, text)
	if kind == "vehicle" then return "secondary" end
	local env = jumpbar.env
	local px = env.bodyPx()
	local w = jumpbar.BUTTON_EXTRA + env.textWidth(tostring(text or ""), px)
	local list = type(params) == "table" and params.primaryButtons or nil
	for _, b in ipairs(type(list) == "table" and list or {}) do
		local d = type(b) == "table" and not b.customItem and b.description or nil
		w = w + jumpbar.BUTTON_GAP + jumpbar.BUTTON_EXTRA + (type(d) == "string" and env.textWidth(d, px) or 0)
	end
	local sec = type(params) == "table" and params.secondaryButtons or nil
	local any = false
	for _, b in ipairs(type(sec) == "table" and sec or {}) do
		any = true
		local custom = type(b) == "table" and b.customItem ~= nil
		w = w + jumpbar.BUTTON_GAP + (custom and jumpbar.CUSTOM_SECONDARY or jumpbar.ICON_BUTTON)
	end
	-- base's spacer between the two kinds: one gap more
	if any then w = w + jumpbar.BUTTON_GAP end
	if w <= jumpbar.ROOM then return "primary" end
	return "secondary"
end

------------------------------------------------------------------------
-- the note: from a window's plugin to its bar
------------------------------------------------------------------------

-- the note of the plugin last called, nil once a bar took it
jumpbar.pending = nil
local noteSeq = 0

-- A plugin's call (in the window's body): the window noted for its bar.
-- Returns the slot the plugin's recipe is given ({ kind, entity, gameCtx,
-- barred = whether a bar took it, seq }).
function jumpbar.note(kind, params)
	noteSeq = noteSeq + 1
	local p = type(params) == "table" and params or {}
	local slot = { kind = kind, entity = p.entityId, gameCtx = p.gameCtx, barred = false, seq = noteSeq }
	-- the recipe and its context stay out of the slot (it goes into the
	-- plugin's props): compared once, at the bar's call
	jumpbar.pending = { slot = slot, rid = safe(jumpbar.env.recipeId), ctx = safe(jumpbar.env.ctx) }
	return slot
end

local function same(a, b)
	if a == nil or b == nil then return true end
	local ok, eq = pcall(function() return a == b end)
	return ok and eq
end

-- A bar's call: the note taken away, and the slot when it is this bar's.
-- Returns slot or nil, why (no slot), the bar's tags, its kind.
function jumpbar.take(params)
	local p = jumpbar.pending
	jumpbar.pending = nil
	local tags = jumpbar.tagsOf(params)
	local kind = jumpbar.kindOf(tags)
	if kind == nil then return nil, "not a line, vehicle or station bar", tags, nil end
	if p == nil then return nil, "no note", tags, kind end
	if p.slot.kind ~= kind then return nil, "the note is of a " .. tostring(p.slot.kind) .. " window", tags, kind end
	if not same(p.rid, safe(jumpbar.env.recipeId)) then return nil, "the note is of another recipe", tags, kind end
	if not same(p.ctx, safe(jumpbar.env.ctx)) then return nil, "the note is of another body", tags, kind end
	if type(p.slot.entity) ~= "number" then return nil, "the note has no entity", tags, kind end
	return p.slot, nil, tags, kind
end

------------------------------------------------------------------------
-- the record (the e2e's jumpshow bar)
------------------------------------------------------------------------

jumpbar.state = nil
jumpbar.bars = nil
local barsN = 0

function jumpbar.reset()
	jumpbar.state = { installed = false, why = "not installed", calls = 0, draws = 0, missing = 0, stepAside = 0,
		failed = 0 }
	jumpbar.bars = {}
	barsN = 0
	jumpbar.pending = nil
	noteSeq = 0
end
jumpbar.reset()

-- A bar of the three kinds drawn: its record, kept (the newest
-- BARS_MAX); a change from its last is one entry of the record (trace).
local function record(kind, entity, added, why, where, tags)
	local recipe = safe(jumpbar.env.recipeName)
	-- a bar with no note: one record a kind and recipe (an industry
	-- window's Configure has the station window's tag)
	local key = tostring(kind) .. ":" .. (entity ~= nil and tostring(entity) or ("?" .. tostring(recipe)))
	local b = jumpbar.bars[key]
	local tagText = table.concat(tags or {}, ",")
	local changed = b == nil or b.added ~= added or b.why ~= why or b.where ~= where or b.tagText ~= tagText
	if b == nil then
		barsN = barsN + 1
		b = { kind = kind, entity = entity, n = barsN, calls = 0 }
		jumpbar.bars[key] = b
		local count, oldest = 0, nil
		for k, x in pairs(jumpbar.bars) do
			count = count + 1
			if oldest == nil or x.n < jumpbar.bars[oldest].n then oldest = k end
		end
		if count > jumpbar.BARS_MAX and oldest then jumpbar.bars[oldest] = nil end
	end
	b.calls = b.calls + 1
	b.added, b.why, b.where, b.tags, b.tagText, b.recipe = added, why, where, tags or {}, tagText, recipe
	if changed then
		pcall(function()
			trace().add("jump.bar", { kind = kind, entity = entity, added = added, why = why, where = where, tags = tagText,
				recipe = recipe })
		end)
	end
end

-- For jumpshow: { installed, why, calls (the wrap's calls caught), draws
-- (its bodies run), missing (a line, vehicle or station bar with no note
-- of its window), stepAside, failed, bars = newest first: { kind, entity,
-- added, where, why, tags, recipe (the window's), calls, shown (the
-- button's last answer) } }.
function jumpbar.read()
	local s = jumpbar.state
	local out = { installed = s.installed, why = s.why, calls = s.calls, draws = s.draws, missing = s.missing,
		stepAside = s.stepAside, failed = s.failed, bars = {} }
	local list = {}
	for _, b in pairs(jumpbar.bars) do list[#list + 1] = b end
	table.sort(list, function(a, b) return a.n > b.n end)
	local okJ, j = pcall(jumpMod)
	for _, b in ipairs(list) do
		local d = okJ and j.drawn and j.drawn[tostring(b.kind) .. ":" .. tostring(b.entity)] or nil
		local shown = nil
		if d then shown = d.show end
		out.bars[#out.bars + 1] = { kind = b.kind, entity = b.entity, added = b.added, where = b.where, why = b.why,
			tags = b.tags, recipe = b.recipe, calls = b.calls, shown = shown }
	end
	return out
end

------------------------------------------------------------------------
-- the button's answer (the bar's button and the plugin's alike)
------------------------------------------------------------------------

-- base's state:hasExpired() (the window closed): true only when it says
-- so; a state without it, or one that raises, reads as open
local function expired(state)
	local ok, r = pcall(function() return state:hasExpired() end)
	return ok and r == true
end

-- Hooks of a recipe body: the last answer of jump.check(kind, entity)
-- (false until the first read). Read in a join (the main thread, as the
-- game bar button reads the game), once when mounted, then every
-- jump.READ_SECONDS; only an answer that differs is set (and drawn again).
-- A closed window's read sets nothing (base's useStepStateTimer checks
-- hasExpired so). active(): false while the reads are another's (the
-- plugin whose window's bar has the button); nil: always.
-- entity: a window's own, or a function giving the entity at each read
-- (the line manager's chosen line, lmbutton.lua; nil: none, not shown,
-- nothing read). The answer: { show, town, entity (the one read), why
-- (none read only) }; another entity is another answer.
function jumpbar.useAnswer(kind, entity, active)
	local react = jumpbar.env.react()
	local g, jump = guard(), jumpMod()
	-- hooks first, on every draw (a return before them would change their
	-- count between two draws)
	local shown = react.useState(false)
	local asked = react.useRef(false)
	local first = react.useRef(true)
	local function readNow()
		asked:set(false)
		-- closed while the join waited: nothing to set (and old() of a
		-- closed state leaves a traceback in the log)
		if expired(shown) then return end
		local e = entity
		if type(entity) == "function" then e = entity() end
		local r
		if e == nil then
			r = { show = false, why = "no line chosen" }
		else
			r = jump.check(kind, e)
		end
		local old = shown:old()
		if type(old) ~= "table" or old.show ~= r.show or old.town ~= r.town or old.entity ~= e then
			shown:set({ show = r.show, town = r.town, entity = e, why = e == nil and r.why or nil })
		end
	end
	local function ask()
		if asked:get() or expired(shown) then return end
		if active and not active() then return end
		-- set before the join is queued: a queue that refuses it leaves
		-- the next step to ask again
		asked:set(true)
		local ok = pcall(react.enqueueJoin, g.wrap("read jump " .. kind, readNow), "BhpJump:" .. kind)
		if not ok then asked:set(false) end
	end
	react.onStepTimer(g.wrap("step jump " .. kind, ask), jump.READ_SECONDS)
	if first:get() then
		first:set(false)
		ask()
	end
	return shown:old()
end

------------------------------------------------------------------------
-- the bar's button, the wrap and its call
------------------------------------------------------------------------

-- The button itself, as base's bar makes one (makeActionButtonElement:
-- class primary or secondary, its icon AutoFit, the text beside it on a
-- primary, as the tooltip on a secondary), with the button's id. p: {
-- kind, entity, primary, text, tag, gameCtx, via (jump.press's), log (the
-- guard's name of the click) }.
function jumpbar.buttonNode(p)
	local builtin = jumpbar.env.builtin()
	local H = builtin.type.Orientation.Horizontal
	local jump = jumpMod()
	local scaling = builtin.type.ImageViewScaling
	return builtin.Button{
		meta = { id = jump.buttonId(p.kind, p.entity), class = p.primary and "primary" or "secondary",
			tooltip = not p.primary and p.text or nil, tag = p.tag },
		onClick = guard().wrap(p.log or ("click jump bar " .. tostring(p.kind)), function()
			jump.press(p.kind, p.entity, p.gameCtx, p.via or "bar")
		end),
		content = builtin.Component{
			layout = builtin.BoxLayout{ orientation = H, children = {
				builtin.ImageView{ path = jump.ICON, scaling = scaling and scaling.AutoFit or nil },
				p.primary and builtin.TextView{ meta = { class = "font-scale-body" }, text = p.text } or nil,
			} },
		},
	}
end

-- The button in the bar (a customItem of base's bar, so drawn as base's
-- own). p: { kind, entity, primary, text, tag, gameCtx }.
function jumpbar.itemBody(p)
	local builtin = jumpbar.env.builtin()
	local H = builtin.type.Orientation.Horizontal
	local now = jumpbar.useAnswer(p.kind, p.entity)
	if not (type(now) == "table" and now.show) then
		-- an empty layout, not nil (a recipe's root is a layout)
		return builtin.BoxLayout{ orientation = H, children = {} }
	end
	return builtin.BoxLayout{ orientation = H, children = {
		jumpbar.buttonNode{ kind = p.kind, entity = p.entity, primary = p.primary, text = p.text, tag = p.tag,
			gameCtx = p.gameCtx, via = "bar" },
	} }
end

-- The button for a window with no bar (under its title): a bar of base's
-- own with the button as its one primary, so base's bar style (its margin,
-- the button's padding, height, ground and icon size: they are set under
-- the bar's recipe) is the one of the button in a bar. The bar below this
-- mod's wrap (or the field's when not installed), so no note is taken.
-- Where there is no bar to call, the button alone. p: { kind, entity,
-- text, gameCtx }.
function jumpbar.titleBar(p)
	local builtin = jumpbar.env.builtin()
	local button = jumpbar.buttonNode{ kind = p.kind, entity = p.entity, primary = true, text = p.text,
		gameCtx = p.gameCtx, via = "title", log = "click jump " .. tostring(p.kind) }
	local bar = jumpbar.below
	if type(bar) ~= "function" then bar = safe(function() return jumpbar.env.ewu().ActionButtonBar end) end
	if type(bar) == "function" then
		local ok, node = pcall(bar, { primaryButtons = { { description = p.text, icon = jumpMod().ICON, customItem = button } } })
		if ok and node ~= nil then return node end
		if not ok then guard().report("draw the planner button's bar", node) end
	end
	return builtin.BoxLayout{ orientation = builtin.type.Orientation.Horizontal, children = { button } }
end

-- The params a bar's call goes on with: the button added when the bar
-- took a note of its window. Returns params (a copy when added) and the
-- slot (nil when not).
function jumpbar.decide(params)
	local slot, why, tags, kind = jumpbar.take(params)
	-- another kind of window's bar: as it came, no record
	if kind == nil then return params, nil end
	if not slot then
		jumpbar.state.missing = jumpbar.state.missing + 1
		record(kind, nil, false, why, nil, tags)
		return params, nil
	end
	local tag = jumpbar.tagOf(kind)
	if jumpbar.has(params, tag) then
		record(kind, slot.entity, false, "there already", nil, tags)
		return params, nil
	end
	local text = jumpbar.env.text()
	local where = jumpbar.placement(kind, params, text)
	local item = jumpbar.item{ kind = kind, entity = slot.entity, primary = where == "primary", text = text, tag = tag,
		gameCtx = slot.gameCtx }
	local out = jumpbar.withButton(params, { tag = tag, description = text, icon = jumpMod().ICON, customItem = item }, where)
	record(kind, slot.entity, true, nil, where, tags)
	return out, slot
end

-- The index of a call's params among its arguments (react.ref and
-- react.style come first, as base's react splits them), nil for none.
local function paramsIndex(args)
	for i = 1, args.n do
		local a = args[i]
		if type(a) == "table" and a.is_react_ref_info ~= true and a.is_react_style_info ~= true then return i end
	end
	return nil
end

-- The wrap's call (its replacement: runs in the window's body). Makes the
-- wrap's node with the button in the params; on a failure, with the params
-- as they came; then the bar below itself; then nothing.
function jumpbar.call(wrapper, below, ...)
	local react = jumpbar.env.react()
	local args = pack(...)
	local st = jumpbar.state
	st.calls = st.calls + 1
	-- another mod replaced the bar below: the wrap would make base's in its
	-- place, so this bar is theirs, without the button (the plugin keeps it
	-- under the title)
	if safe(jumpbar.env.replaced, below) then
		jumpbar.pending = nil
		st.stepAside = st.stepAside + 1
		local ok, node = pcall(below, unpackRange(args, 1, args.n))
		if ok then return node end
		guard().report("call the action bar", node)
		return nil
	end
	local ok, node = pcall(function()
		local i = paramsIndex(args)
		local out, slot = jumpbar.decide(i and args[i] or nil)
		if slot == nil then return react.CallOriginalRecipe(wrapper, unpackRange(args, 1, args.n)) end
		local a2 = pack(unpackRange(args, 1, args.n))
		a2[i] = out
		local n = react.CallOriginalRecipe(wrapper, unpackRange(a2, 1, a2.n))
		slot.barred = true
		return n
	end)
	if ok then return node end
	jumpbar.pending = nil
	st.failed = st.failed + 1
	guard().report("add the planner button to the action bar", node)
	local ok2, node2 = pcall(react.CallOriginalRecipe, wrapper, unpackRange(args, 1, args.n))
	if ok2 then return node2 end
	local ok3, node3 = pcall(below, unpackRange(args, 1, args.n))
	if ok3 then return node3 end
	return nil
end

-- The wrap's body: the bar below with these params; on a failure, the bar
-- below without this mod's button; then no child (an empty list: react
-- indexes a wrapper's result).
function jumpbar.render(below, params)
	local react = jumpbar.env.react()
	jumpbar.state.draws = jumpbar.state.draws + 1
	local ok, node = pcall(react.CallOriginalRecipe, below, params)
	if ok then return node end
	jumpbar.state.failed = jumpbar.state.failed + 1
	guard().report("draw the action bar", node)
	local plain = jumpbar.without(params)
	if plain ~= params then
		local ok2, node2 = pcall(react.CallOriginalRecipe, below, plain)
		if ok2 then return node2 end
	end
	return {}
end

-- The install (a react-replacement-config's doReplaceFn, before the UI
-- starts): once. A failure leaves base's bar as it was and the buttons
-- under the windows' titles; one log line.
function jumpbar.install(replacementApi)
	if jumpbar.state.installed then return true end
	local ok, err = pcall(function()
		local env = jumpbar.env
		local react, ewu = env.react(), env.ewu()
		local below = ewu.ActionButtonBar
		if type(below) ~= "function" then error("entity_window_util.ActionButtonBar is not there") end
		if type(react.RegisterWrapperRecipe) ~= "function" or type(react.CallOriginalRecipe) ~= "function" then
			error("this build has no wrapper recipes")
		end
		if type(replacementApi) ~= "table" or type(replacementApi.ReplaceRecipe) ~= "function" then
			error("no ReplaceRecipe given")
		end
		jumpbar.item = react.RegisterRecipe("BhpJumpBarButton", function(p)
			local okB, out = guard().call("render the bar's planner button", jumpbar.itemBody, type(p) == "table" and p or {})
			if okB then return out end
			local builtin = env.builtin()
			return builtin.BoxLayout{ orientation = builtin.type.Orientation.Horizontal, children = {} }
		end)
		local wrapper
		wrapper = react.RegisterWrapperRecipe("BhpActionButtonBar", below, function(params)
			return jumpbar.render(below, params)
		end)
		replacementApi.ReplaceRecipe(wrapper, function(...)
			return jumpbar.call(wrapper, below, ...)
		end)
		ewu.ActionButtonBar = wrapper
		jumpbar.below, jumpbar.wrapper = below, wrapper
	end)
	jumpbar.state.installed = ok
	jumpbar.state.why = not ok and tostring(err) or nil
	if not ok then guard().report("install the planner button of the action bar", err) end
	pcall(function() trace().add("jump.barinstall", { installed = ok, why = jumpbar.state.why }) end)
	return ok
end

return jumpbar
