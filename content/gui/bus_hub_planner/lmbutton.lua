-- Bus Hub Planner: the "Open the planner" button in base's line manager,
-- in the row of a line's action buttons, left of base's auto-rename (A+).
-- Why: from a line chosen in the line manager, the planner took the town's
-- window and a search for the line's group; the button opens the planner
-- of that town on the lines tab with the line's group chosen, as the line
-- window's button does (jump.press, kind "line").
--
-- The row is a local recipe of base's manager window, with no extension
-- point (manager_window.tl LinePanelActionButtons). Its icon buttons come
-- from a module field, button_react_util.makeIconToggleButton, looked up
-- at each call, so the field is wrapped (other mods put their buttons
-- there so): called with the auto-rename icon in that recipe, the wrap
-- gives back a row of this mod's button recipe and base's A+, always that
-- shape; any other call, the node as base made it. The wrap reads nothing
-- of the game and calls no hooks (base's recipe keeps its hooks' count):
-- the button recipe reads, in a join (jumpbar.useAnswer).
--
-- Which line: the row's params are not reachable from the wrap. The name
-- row under the buttons (LineOrDepotNameFilling, there only while one line
-- alone is chosen, never for a depot or two lines) draws the line's cargo
-- icons with the field line_react_util.LineCargoDisplay, which is wrapped
-- too: called in that recipe with a lineEntity and no stopIndex, the line
-- is the chosen one, until that name row unmounts (react.onUnmount, a hook
-- of the name row's recipe). Two lines chosen, a depot, the manager
-- closed: no name row, no line, no button. That field is wrapped at the
-- first A+ call, not at the install: other mods may still replace the
-- LineCargoDisplay recipe while the UI starts, which takes base's own
-- function.
--
-- Each field is wrapped once: the wrap and a holder of the function it
-- calls are kept in base's module table, which outlives this module across
-- a reload of the UI; a second install points the holder at the new module.
-- Another mod's wrap of the field, made before or after, stays in the
-- chain. A failure in this mod's part gives base's node back and logs one
-- warn line.
local lmbutton = {}

local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"

-- base's auto-rename icon (manager_window.tl iconPaths.abAutoRename, 40444
-- and 40464)
lmbutton.AUTO_RENAME_ICON = "::/gui/line_vehicle_mgmt/icons/symbol_autorename.tga"
-- the recipes whose bodies call the two fields
lmbutton.ROW_RECIPE = "LinePanelActionButtons"
lmbutton.NAME_RECIPE = "LineOrDepotNameFilling"
-- the key of the holder in base's two module tables
lmbutton.MARK = "hummer_bus_hub_planner_lmbutton"
lmbutton.BUTTON_ID = "hummer_bus_hub_planner.lm_button"
lmbutton.TAG = "hummer_bus_hub_planner.lineManager.open"
-- the A+ button's own class, so the button looks as the row's icon buttons
lmbutton.CLASS = "vehicle-button, secondary"
-- the icon's class: at most 24 (bhp.css.lua), A+'s icon's own size
lmbutton.ICON_CLASS = "bhp-lm-icon"
-- jump.press's via
lmbutton.VIA = "linemanager"

local function pack(...)
	return { n = select("#", ...), ... }
end

local function safe(fn, ...)
	local ok, r = pcall(fn, ...)
	if ok then return r end
	return nil
end

local function jumpMod() return require(P .. "jump.lua") end
local function jumpbar() return require(P .. "jumpbar.lua") end
local function guard() return require(P .. "guard.lua") end
local function trace() return require(P .. "trace.lua") end

-- The game's react and base's modules, replaceable for the unit tests.
lmbutton.env = {
	react = function() return ug_require "::/gui/main/react.lua" end,
	builtin = function() return ug_require "::/gui/main/builtin.lua" end,
	buttons = function() return ug_require "::/gui/main/button_react_util.tl" end,
	lineReact = function() return ug_require "::/gui/line_vehicle_mgmt/line_react_util.tl" end,
	-- the recipe whose body runs now (react.lua of 40444 and 40464); nil
	-- where it cannot be read
	recipeName = function()
		local r = lmbutton.env.react()
		if type(r.getCurrentRecipeName) ~= "function" then return nil end
		return r.getCurrentRecipeName()
	end,
	-- the running body's context: which name row a line is of
	ctx = function()
		local r = lmbutton.env.react()
		if type(r.getCallingRecipeCtx) ~= "function" then return nil end
		return r.getCallingRecipeCtx()
	end,
	text = function() return require(P .. "model.lua").T("BHP_OPEN") end,
	-- one log line (the logging policy's warn, as game_read.log writes it;
	-- that module is not loaded here: the install runs before the UI starts)
	emit = function(line)
		if debugPrint then pcall(debugPrint, line) else pcall(print, line) end
	end,
	diagWarn = function(key, msg, data) return require(P .. "diag.lua").warn(key, msg, data, "warn") end,
}

------------------------------------------------------------------------
-- the record (the e2e's jumpshow lm)
------------------------------------------------------------------------

local warned = {}
local named = nil
local namedSeq = 0

function lmbutton.reset()
	lmbutton.state = { installed = false, why = "not installed", nameWatched = false, nameWhy = nil, rows = 0,
		named = 0, forgot = 0, failed = 0 }
	lmbutton.drawn = nil
	lmbutton.last = nil
	warned = {}
	named = nil
	namedSeq = 0
end
lmbutton.reset()

-- A warn line once per key (and its entry in diag, kept in the save data).
local function warnOnce(key, msg)
	pcall(lmbutton.env.diagWarn, "lmbutton." .. key, tostring(msg), { what = "the line manager's planner button" })
	if warned[key] then return end
	warned[key] = true
	pcall(lmbutton.env.emit, "[BHP] warn the line manager's planner button: " .. tostring(msg))
end
lmbutton.warnOnce = warnOnce

------------------------------------------------------------------------
-- the chosen line (the name row)
------------------------------------------------------------------------

-- The line the name row shows now, nil when there is no name row.
function lmbutton.selected()
	return named and named.line or nil
end

local function same(a, b)
	local ok, eq = pcall(function() return a == b end)
	return ok and eq
end

-- A name row unmounted: its line forgotten. By its body's context when
-- both are known (a name row mounted for another line before this one
-- unmounted keeps that line), else by the line.
function lmbutton.forget(line, ctx)
	local n = named
	if n == nil then return end
	local mine
	if n.ctx ~= nil and ctx ~= nil then mine = same(n.ctx, ctx) else mine = n.line == line end
	if not mine then return end
	named = nil
	lmbutton.state.forgot = lmbutton.state.forgot + 1
end

-- The wrap of LineCargoDisplay's work (before base's call): in the name
-- row's body, the line noted, forgotten when that row unmounts.
function lmbutton.nameRow(...)
	local args = pack(...)
	local p = args[args.n]
	if type(p) ~= "table" or type(p.lineEntity) ~= "number" or p.stopIndex ~= nil then return end
	if safe(lmbutton.env.recipeName) ~= lmbutton.NAME_RECIPE then return end
	local line, ctx = p.lineEntity, safe(lmbutton.env.ctx)
	namedSeq = namedSeq + 1
	named = { line = line, ctx = ctx, seq = namedSeq }
	lmbutton.state.named = lmbutton.state.named + 1
	lmbutton.env.react().onUnmount(function() lmbutton.forget(line, ctx) end)
end

-- Wraps line_react_util.LineCargoDisplay once (the first A+ call). The
-- wrap runs this module's part in a pcall and then whatever was in the
-- field (base's recipe or another mod's wrap) with the same arguments.
function lmbutton.watchNameRow()
	local st = lmbutton.state
	if st.nameWatched then return true end
	local ok, err = pcall(function()
		local t = lmbutton.env.lineReact()
		local holder = t[lmbutton.MARK]
		if type(holder) == "table" then
			holder.impl = lmbutton.nameRow
			return
		end
		local below = t.LineCargoDisplay
		if type(below) ~= "function" then error("line_react_util.LineCargoDisplay is not there") end
		holder = { impl = lmbutton.nameRow }
		t[lmbutton.MARK] = holder
		t.LineCargoDisplay = function(...)
			local impl = holder.impl
			if type(impl) == "function" then pcall(impl, ...) end
			return below(...)
		end
	end)
	st.nameWatched = true
	st.nameWhy = not ok and tostring(err) or nil
	if not ok then warnOnce("name", "the chosen line cannot be read: " .. tostring(err)) end
	return ok
end

------------------------------------------------------------------------
-- the button
------------------------------------------------------------------------

-- A press (the button's onValueChange, the e2e's lmjump): the line the name row
-- shows at the press, not the one the button last read (a line chosen
-- since is the one meant). Returns jump.press's answer, or { action =
-- "none", why } with no line chosen.
function lmbutton.press()
	local line = lmbutton.selected()
	local r
	if line == nil then
		r = { via = lmbutton.VIA, kind = "line", action = "none", why = "no line chosen" }
		pcall(function() trace().add("jump.press", r) end)
	else
		r = jumpMod().press("line", line, nil, lmbutton.VIA)
	end
	lmbutton.last = r
	return r
end

-- The button itself: base's ToggleButton with the A+ button's class, as
-- A+ and the colour button are (button_react_util.makeIconToggleButton
-- makes one, without an id). Not a Button: base gives a Button of the class
-- secondary a border and no ground (default.css.lua), a ToggleButton the
-- row's ground and no border. It never stays on: a value given wins over
-- the ToggleButton's own state, 0 too (builtin.lua, 40444 and 40464), so
-- it is drawn off after a press and each press calls onValueChange.
function lmbutton.buttonNode(line)
	local builtin = lmbutton.env.builtin()
	local scaling = builtin.type.ImageViewScaling
	return builtin.ToggleButton{
		meta = { id = lmbutton.BUTTON_ID, class = lmbutton.CLASS, tooltip = lmbutton.env.text(), tag = lmbutton.TAG,
			enabled = true },
		value = 0,
		onValueChange = guard().wrap("click line manager jump", function() lmbutton.press() end),
		content = builtin.ImageView{ meta = { class = lmbutton.ICON_CLASS }, path = jumpMod().ICON,
			scaling = scaling and scaling.AutoFit or nil },
	}
end

-- The button recipe's body: shown while the chosen line is one the
-- planner works with (read in a join, again each jump.READ_SECONDS), else
-- an empty layout.
function lmbutton.itemBody()
	local builtin = lmbutton.env.builtin()
	local H = builtin.type.Orientation.Horizontal
	local now = jumpbar().useAnswer("line", lmbutton.selected)
	local shown = type(now) == "table" and now.show == true and type(now.entity) == "number"
	-- what was drawn, for jumpshow (a table changed, no log)
	local why = nil
	if type(now) == "table" then
		why = now.why
		local d = type(now.entity) == "number" and jumpMod().drawn["line:" .. tostring(now.entity)] or nil
		if d then why = d.why end
	end
	lmbutton.drawn = { line = type(now) == "table" and now.entity or nil, show = shown,
		town = shown and now.town or nil, why = not shown and (why or "not read yet") or nil }
	if not shown then
		-- an empty layout, not nil (a recipe's root is a layout)
		return builtin.BoxLayout{ orientation = H, children = {} }
	end
	return builtin.BoxLayout{ orientation = H, children = { lmbutton.buttonNode(now.entity) } }
end

------------------------------------------------------------------------
-- the wrap of makeIconToggleButton
------------------------------------------------------------------------

-- The wrap's work: node, base's (or the field's) node; the rest, the
-- call's arguments. Returns the row or node.
function lmbutton.toggle(node, className, path)
	if path ~= lmbutton.AUTO_RENAME_ICON then return node end
	local name = safe(lmbutton.env.recipeName)
	if name ~= nil and name ~= lmbutton.ROW_RECIPE then return node end
	local item = lmbutton.item
	if type(item) ~= "function" then return node end
	local ok, out = pcall(function()
		lmbutton.watchNameRow()
		local builtin = lmbutton.env.builtin()
		return builtin.Component{
			layout = builtin.BoxLayout{ orientation = builtin.type.Orientation.Horizontal, children = { item({}), node } },
		}
	end)
	if not ok then
		lmbutton.state.failed = lmbutton.state.failed + 1
		warnOnce("row", "not added to the row: " .. tostring(out))
		return node
	end
	lmbutton.state.rows = lmbutton.state.rows + 1
	return out
end

-- The install (the action bar's react-replacement-config, before the UI
-- starts): the button recipe registered, the field wrapped once. A field
-- that is not there: no wrap, one warn line. Returns whether installed.
function lmbutton.install()
	local st = lmbutton.state
	if st.installed then return true end
	local ok, err = pcall(function()
		local env = lmbutton.env
		local react, t = env.react(), env.buttons()
		if type(t) ~= "table" then error("button_react_util is not there") end
		local holder = t[lmbutton.MARK]
		if type(holder) ~= "table" then
			local below = t.makeIconToggleButton
			if type(below) ~= "function" then error("button_react_util.makeIconToggleButton is not there") end
			holder = {}
			t[lmbutton.MARK] = holder
			t.makeIconToggleButton = function(...)
				local node = below(...)
				local impl = holder.impl
				if type(impl) ~= "function" then return node end
				local okI, out = pcall(impl, node, ...)
				if okI and out ~= nil then return out end
				return node
			end
		end
		lmbutton.item = react.RegisterRecipe("BhpLineManagerButton", function()
			local okB, out = guard().call("render the line manager's planner button", lmbutton.itemBody)
			if okB then return out end
			local builtin = env.builtin()
			return builtin.BoxLayout{ orientation = builtin.type.Orientation.Horizontal, children = {} }
		end)
		-- a reload of the UI: the wrap made before calls this module now
		holder.impl = lmbutton.toggle
	end)
	st.installed = ok
	st.why = not ok and tostring(err) or nil
	if not ok then warnOnce("install", "not installed: " .. tostring(err)) end
	pcall(function() trace().add("jump.lminstall", { installed = ok, why = st.why }) end)
	return ok
end

-- For jumpshow: { installed, why, nameWatched (the name row's field
-- wrapped), nameWhy, rows (A+ rows given the button), named (name rows
-- seen), forgot (name rows unmounted), failed, selected (the line chosen
-- now, nil: none), drawn = { line, show, town, why } (the button's last
-- draw), last (its last press) }.
function lmbutton.read()
	local s = lmbutton.state
	return { installed = s.installed, why = s.why, nameWatched = s.nameWatched, nameWhy = s.nameWhy, rows = s.rows,
		named = s.named, forgot = s.forgot, failed = s.failed, selected = lmbutton.selected(), drawn = lmbutton.drawn,
		last = lmbutton.last }
end

return lmbutton
