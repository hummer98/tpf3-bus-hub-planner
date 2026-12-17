-- Bus Hub Planner, spike: can the planner's window reach base's platform
-- choice (the line manager's TerminalSelection and SelectTerminalButton,
-- gui/line_vehicle_mgmt/line_manager_panel.tl:56, 129) from its own Lua
-- state? tf3ctl's eval runs in the GUI script's state, where react, package
-- and api.gui are nil (measured 2026-12-05), so the question is asked here,
-- in the react state the window lives in, through the e2e's read vanillaprobe
-- (e2e_bridge.dump).
--
-- Read only: it looks at tables and types and calls nothing of base's
-- that registers or makes anything. Not called: require or ug_require of
-- base's line manager files (that would register their recipes again),
-- api.gui.react.detail.makeRecipeId (it makes the id RegisterRecipe
-- registers under; whether it only looks one up is not on record), and no
-- recipe found is drawn. Nothing runs unless the read asks: nothing for the
-- player to see, nothing on a frame.
--
-- The two ways in that need no call:
--   - react.lua keeps every recipe's name in a local table,
--     recipeFnToRecipeName (react.lua:5), which react.GetRecipeName reads
--     (react.lua:441): its upvalue, if the game's Lua has
--     debug.getupvalue (debug.sethook is missing in TF3's [計測
--     2026-11-22]; getupvalue is not on record). Its keys are the recipe
--     functions, the same a file gets from react.RegisterRecipe. A name
--     found there says the function is in this state; whether the planner
--     can draw it (its params, its context) is another question, not
--     asked here.
--   - package.loaded: whether base's line manager files are loaded in this
--     state, and what they hand out (line_manager_panel.tl returns only
--     LineManagerPanel; TerminalSelection is a local of it).
local spike = {}

-- the recipes asked for; BhpStopRow is the planner's own, the control (a
-- name the table must have when the way works at all)
spike.NAMES = { "TerminalSelection", "SelectTerminalButton", "LineStopItem", "LineManagerPanel", "BhpStopRow" }
-- package.loaded keys worth listing (at most MAX_KEYS)
spike.PATTERNS = { "line_vehicle_mgmt", "line_manager" }
spike.MAX_KEYS = 20
spike.MAX_UPVALUES = 60

local function typeOf(fn)
	local ok, v = pcall(fn)
	if not ok then return "error: " .. tostring(v) end
	return type(v)
end

-- The upvalue named name of function f, by debug.getupvalue: value, or nil
-- and why.
local function upvalue(dbg, f, name)
	if type(f) ~= "function" then return nil, "no function" end
	for i = 1, spike.MAX_UPVALUES do
		local ok, n, v = pcall(dbg.getupvalue, f, i)
		if not ok then return nil, "getupvalue raised: " .. tostring(n) end
		if n == nil then break end
		if n == name then return v end
	end
	return nil, "no upvalue " .. name
end

-- env: { react (the module ui.lua has from ug_require), debug, package,
-- api, global (a function name -> the global's value, pcall'd) }. Returns a
-- table of plain values.
function spike.probe(env)
	env = env or {}
	local out = { names = {}, notes = {} }
	local function note(s) out.notes[#out.notes + 1] = s end
	local react, dbg, pkg = env.react, env.debug, env.package
	-- what there is to look at
	out.types = {
		react = type(react),
		getRecipeName = type(react) == "table" and type(react.GetRecipeName) or "nil",
		getRecipeId = type(react) == "table" and type(react.GetRecipeId) or "nil",
		debug = type(dbg),
		getupvalue = type(dbg) == "table" and type(dbg.getupvalue) or "nil",
		package = type(pkg),
		reactGlobal = typeOf(function() return env.global("_react") end),
		reactRecipes = typeOf(function() return env.global("_react").recipes end),
		apiGuiReact = typeOf(function() return env.api.gui.react end),
		makeRecipeId = typeOf(function() return env.api.gui.react.detail.makeRecipeId end),
	}
	-- the count of recipes base's react state holds (_react.recipes, by id)
	local okN, n = pcall(function()
		local c = 0
		for _ in pairs(env.global("_react").recipes) do c = c + 1 end
		return c
	end)
	if okN then out.recipeIds = n else note("_react.recipes not counted: " .. tostring(n)) end
	-- the names, through GetRecipeName's table
	local names = nil
	if out.types.getupvalue == "function" and out.types.getRecipeName == "function" then
		local t, why = upvalue(dbg, react.GetRecipeName, "recipeFnToRecipeName")
		if type(t) == "table" then names = t else note("names table: " .. tostring(why or type(t))) end
	else
		note("no debug.getupvalue or no react.GetRecipeName: the names table cannot be read")
	end
	if names then
		local byName, count = {}, 0
		local ok, err = pcall(function()
			for fn, name in pairs(names) do
				count = count + 1
				if type(name) == "string" and byName[name] == nil then byName[name] = fn end
			end
		end)
		if not ok then note("names table not walked: " .. tostring(err)) end
		out.namesCount = count
		for _, want in ipairs(spike.NAMES) do
			local fn = byName[want]
			local rec = { found = fn ~= nil, kind = fn ~= nil and type(fn) or nil }
			if fn ~= nil and out.types.getRecipeId == "function" then
				local okI, id = pcall(react.GetRecipeId, fn)
				rec.id = okI and tostring(id) or ("error: " .. tostring(id))
			end
			out.names[want] = rec
		end
	end
	-- base's line manager files in package.loaded
	local keys = {}
	if type(pkg) == "table" then
		local ok, err = pcall(function()
			for k, v in pairs(pkg.loaded or {}) do
				if type(k) == "string" and #keys < spike.MAX_KEYS then
					for _, p in ipairs(spike.PATTERNS) do
						if k:find(p, 1, true) then
							local name = nil
							if type(v) == "function" and out.types.getRecipeName == "function" then
								local okR, r = pcall(react.GetRecipeName, v)
								if okR then name = r end
							end
							keys[#keys + 1] = { key = k, kind = type(v), recipe = name }
							break
						end
					end
				end
			end
		end)
		if not ok then note("package.loaded not walked: " .. tostring(err)) end
	end
	out.loaded = keys
	-- the answer in short
	local ts = out.names.TerminalSelection
	if ts and ts.found then
		out.verdict = "in names table: the recipe function is in this state (whether the planner can draw it is not asked)"
	elseif names then
		out.verdict = "not registered in this state (the names table has no TerminalSelection)"
	else
		out.verdict = "unknown: the names table cannot be read"
	end
	return out
end

return spike
