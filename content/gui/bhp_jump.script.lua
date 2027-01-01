-- Bus Hub Planner: the "Open the planner" button of base's line, vehicle
-- and station windows (bhp_jump_line/vehicle/station.res.lua, jump.lua):
-- the planner's bus and tram icon and the town section's text; a press is
-- jump.press, the e2e's jump command's too.
--
-- The button stands in the window's action bar, beside base's buttons
-- (jumpbar.lua, installed by bhp_jump_bar.res.lua). These plugins tell the
-- bar which window it is of: each is a plain function the window's body
-- calls before it calls its bar, and notes the window then (jumpbar.note).
-- A window whose bar did not take the note (the window has no bar, as a
-- street stop's; the bar's wrap is not there; or another mod wrapped the
-- bar after this one, jumpbar.lua) gets the button here,
-- under its notifications, as one line: in a bar of base's own, so it looks
-- as the button in a bar does.
--
-- Whether it is drawn (jump.shows) reads the game, so it is read in a join
-- (the main thread, as the game bar button reads the game, gamebar.lua):
-- once when the button mounts, then every jump.READ_SECONDS (base's
-- construction menu reads its own so: an onStepTimer and a join), by
-- jumpbar.useAnswer. Only an answer that differs draws the button again
-- (and is one debug entry of the record, jump.check); nothing is read in
-- the recipe's body. A vehicle given a line, a line run into another town:
-- the button comes or goes at the next read. A plugin whose window's bar
-- has the button reads nothing (the bar's button reads).
-- A closed window's read sets nothing (base's useStepStateTimer checks
-- hasExpired so). These windows do not answer the remote probe: they are
-- open in a player's game all the time, and its poll would run there too;
-- the town window section and the planner answer it.
-- A failure leaves the window as it was (NONE) and logs one line (guard).
local module = nil

-- What bhp_jump_*.res.lua name, for when build() fails, or one window's
-- plugin in it: base's usePlugins calls a plugin whether it is there or not,
-- and a nil one takes the game's whole UI down. Plain functions that need no
-- other file; a plugin that gives nil adds nothing.
local NONE = {
	LinePlugin = function() return nil end,
	VehiclePlugin = function() return nil end,
	StationPlugin = function() return nil end,
	condition = function() return false end,
}

local function build()
	local builtin = ug_require "::/gui/main/builtin.lua"
	local react = ug_require "::/gui/main/react.lua"
	local ui = require "hummer_bus_hub_planner::/gui/bus_hub_planner/ui.lua"
	local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
	local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
	local jump = require "hummer_bus_hub_planner::/gui/bus_hub_planner/jump.lua"
	local jumpbar = require "hummer_bus_hub_planner::/gui/bus_hub_planner/jumpbar.lua"
	local T = model.T
	local V = builtin.type.Orientation.Vertical

	-- the planner's recipes registered now, as the town window section
	-- does, not on the first press. Not in the map editor (no button there)
	if not jump.env.editorShown() then guard.call("load ui", ui.get) end

	-- One window's button under its title. kind: "line", "vehicle" or
	-- "station"; params: the plugin's, with the note of its window
	-- (jumpbar.SLOT).
	local function body(kind, params)
		local entity = params.entityId
		local slot = params[jumpbar.SLOT]
		-- the window's bar took the note: the button is there
		local function inBar() return type(slot) == "table" and slot.barred == true end
		local now = jumpbar.useAnswer(kind, entity, function() return not inBar() end)
		if inBar() or not (type(now) == "table" and now.show) then
			-- an empty layout, not nil (a recipe's root is a layout, and stays one)
			return builtin.BoxLayout{ orientation = V, children = {} }
		end
		-- base's bar with the button alone in it: drawn as the button in a
		-- window's bar (jumpbar.titleBar)
		return builtin.BoxLayout{ orientation = V, children = {
			jumpbar.titleBar{ kind = kind, entity = entity, text = T("BHP_OPEN"), gameCtx = params.gameCtx },
		} }
	end

	local m = {}
	-- not in the map editor (no player, no lines there); jump.shows says
	-- no there too
	m.condition = function()
		return not jump.env.editorShown()
	end
	local function plugin(point, kind, name)
		local recipe = react.RegisterPluginRecipe(point, name, function(params)
			local ok, out = guard.call("render " .. name, body, kind, type(params) == "table" and params or {})
			-- guard logged it; an empty layout, not nil
			if not ok then return builtin.BoxLayout{ orientation = V, children = {} } end
			return out
		end)
		-- what the window's body calls (base's usePlugins: the plugin's
		-- recipe, a react.ref first when it is given one, the params last):
		-- the window noted for its bar, then the recipe with the note in a
		-- copy of the params
		return function(...)
			local args = jumpbar.pack(...)
			local p = args[args.n]
			if type(p) == "table" then
				local okN, slot = pcall(jumpbar.note, kind, p)
				if okN then
					local c = {}
					for k, v in pairs(p) do c[k] = v end
					c[jumpbar.SLOT] = slot
					args[args.n] = c
				end
			end
			return recipe(jumpbar.unpackRange(args, 1, args.n))
		end
	end
	-- each window's own: one that cannot load leaves the other two
	local points = {
		{ "LinePlugin", "line", "BhpJumpLine", "::/gui/entity_window/line/line_eow.script.tl", "LineEowExtensionPoint" },
		{ "VehiclePlugin", "vehicle", "BhpJumpVehicle", "::/gui/entity_window/vehicle/vehicle_eow.script.tl",
			"VehicleEowExtensionPoint" },
		{ "StationPlugin", "station", "BhpJumpStation", "::/gui/entity_window/station_group/station_group_eow.script.tl",
			"StationGroupEowExtensionPoint" },
	}
	for _, p in ipairs(points) do
		guard.call("load " .. p[3], function()
			local eow = ug_require(p[4])
			m[p[1]] = plugin(eow[p[5]], p[2], p[3])
		end)
	end
	return m
end

-- The engine loads *.script.lua resources by calling data().
function data()
	if not module then
		local ok, result = pcall(build)
		if not ok then
			-- print, as guard.lua: the line must reach stdout.txt
			pcall(print, "[BHP] error could not start the window buttons: " .. tostring(result))
			pcall(function()
				require("hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua").error("load window buttons", result)
			end)
			result = {}
		end
		for name, fn in pairs(NONE) do
			if result[name] == nil then result[name] = fn end
		end
		module = result
	end
	return module
end
