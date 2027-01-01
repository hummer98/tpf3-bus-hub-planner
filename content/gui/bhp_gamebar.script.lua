-- Bus Hub Planner: the game bar's button (bhp_gamebar.res.lua). A bus icon
-- in a button with no border, as the bar's other buttons, drawn checked
-- while the planner is shown (gamebar.sync,
-- bhp.css.lua); a press is gamebar.press, the e2e's gamebar command's too.
-- Not in the map editor (nil, as base's earnings plugin: no player, no lines
-- there). A failure leaves the bar as it was (NONE) and logs one line.
local module = nil

-- What bhp_gamebar.res.lua names, for when build() fails: base's
-- usePlugins calls a plugin whether it is there or not, and a nil one takes
-- the game's whole UI down. Plain functions that need no other file; a
-- plugin that gives nil adds nothing.
local NONE = { Plugin = function() return nil end }

local function build()
	local builtin = ug_require "::/gui/main/builtin.lua"
	local react = ug_require "::/gui/main/react.lua"
	local game_bar_widgets = ug_require "::/gui/game_bar/game_bar_widgets.tl"
	local ui = require "hummer_bus_hub_planner::/gui/bus_hub_planner/ui.lua"
	local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
	local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
	local gamebar = require "hummer_bus_hub_planner::/gui/bus_hub_planner/gamebar.lua"
	local T = model.T

	-- the planner's recipes registered now, as the town window section does
	-- (bhp_town_card.script.lua), not on the first press. A failure is
	-- caught and recorded; the press tries again. Not in the map editor,
	-- where the bar is drawn too but the button is not (the planner was
	-- loaded there before only with a town window)
	if not gamebar.env.isMapEditor() then guard.call("load ui", ui.get) end

	local m = {}
	m.Plugin = react.RegisterPluginRecipe(game_bar_widgets.GameBarInfoDisplayExtension, "BhpGameBarButton", function()
		-- read once, as base's earnings plugin does (a hook: before any return)
		local editor = react.useRefLazy(function() return gamebar.env.isMapEditor() end)
		-- the highlight: gamebar.sync calls the listener (from base's join
		-- queue) when the planner comes or goes, which draws the button
		-- again; nothing is read each frame. One key a mounted button; the
		-- listener is set again on each draw (the state's closure of now)
		local rev = react.useState(0)
		local key = react.useRefLazy(function() return {} end)
		if editor:get() then return nil end
		gamebar.listen(key:get(), function() rev:set(rev:old() + 1) end)
		react.onUnmount(guard.wrap("unmount BhpGameBarButton", function() gamebar.unlisten(key:get()) end))
		local ok, out = guard.call("render BhpGameBarButton", function()
			local checked = gamebar.shown ~= nil
			gamebar.noteDrawn(checked)
			return builtin.BoxLayout{ orientation = builtin.type.Orientation.Horizontal, children = {
				builtin.Button{
					meta = { id = gamebar.BUTTON_ID, class = gamebar.classFor(gamebar.shown), tooltip = T("BHP_GAMEBAR_TIP") },
					content = builtin.ImageView{ path = gamebar.ICON },
					onClick = guard.wrap("click gamebar", function() gamebar.press() end),
				},
			} }
		end)
		-- guard logged it; the bar goes on without the button
		if not ok then return nil end
		return out
	end)
	return m
end

-- The engine loads *.script.lua resources by calling data().
function data()
	if not module then
		local ok, result = pcall(build)
		if not ok then
			-- print, as guard.lua: the line must reach stdout.txt
			pcall(print, "[BHP] error could not start the game bar button: " .. tostring(result))
			pcall(function()
				require("hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua").error("load game bar button", result)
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
