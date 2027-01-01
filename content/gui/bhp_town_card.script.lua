-- Bus Hub Planner: the town window section (bhp_town_card.res.lua). The
-- button that opens the planner window (ui.lua), alone: the section's title
-- names the planner, and a sentence above the button only repeated it.
-- A failure leaves the town window as it was (NONE) and logs one line.
local module = nil

-- What bhp_town_card.res.lua names, for when build() fails: base's
-- usePlugins calls a plugin whether it is there or not, and a nil one takes
-- the game's whole UI down. Plain functions that need no other file; a
-- plugin that gives nil adds nothing.
local NONE = {
	Plugin = function() return nil end,
	condition = function() return false end,
}

local function build()
	local builtin = ug_require "::/gui/main/builtin.lua"
	local react = ug_require "::/gui/main/react.lua"
	local content_card = ug_require "::/gui/main/content_card.tl"
	local town_eow = ug_require "::/gui/entity_window/town/town_eow.script.tl"
	local ui = require "hummer_bus_hub_planner::/gui/bus_hub_planner/ui.lua"
	local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
	local bridge = require "hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_bridge.lua"
	local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
	local T = model.T
	local V = builtin.type.Orientation.Vertical

	-- the planner's recipes registered now, with this section's, and not on
	-- the first open (a join in a step), as the AoM window registers its
	-- recipes when its script loads. A failure is caught and recorded; the
	-- open button tries again.
	guard.call("load ui", ui.get)

	local Content = react.RegisterRecipe("BhpTownCardContent", function(params)
		-- the remote probe's open command needs a mounted recipe with the
		-- gameCtx: this section is where the player opens the planner too
		bridge.host(react, function() return params.gameCtx end)
		local ok, out = guard.call("render BhpTownCardContent", function()
			return builtin.BoxLayout{ orientation = builtin.type.Orientation.Vertical, children = {
				-- the planner's text buttons' classes (ui.lua partsButton): base's
				-- card button with secondary's border, so it reads as pressable
				-- on the card's ground; "bhp-button" had no style and drew no
				-- border (a pressable thing has a border)
				builtin.Button{
					meta = { class = "bhp-ew, secondary" },
					content = builtin.TextView{ meta = { class = "font-scale-body" }, text = T("BHP_OPEN") },
					onClick = guard.wrap("click open", function() ui.get().open(params.gameCtx, params.entityId) end),
				},
			} }
		end)
		if not ok then
			-- a layout at the root, as every recipe's (ui.lua's header)
			return builtin.BoxLayout{ orientation = V, children = {
				builtin.TextView{ meta = { class = "bhp-card-text" }, text = T("BHP_UI_ERROR", { why = guard.shortError(out) }) },
			} }
		end
		return out
	end)

	local m = {}
	-- not in the map editor (no player, no lines there)
	m.condition = function(params)
		return not (params.state and params.state.isMapEditor)
	end
	m.Plugin = react.RegisterPluginRecipe(town_eow.TownEowExtensionPoint, "BhpTownCard", function(params)
		local ok, result = guard.call("render BhpTownCard", function()
			return builtin.BoxLayout{
				child = content_card.ContentCard{
					title = T("BHP_CARD_TITLE"),
					initialCalloutTextPermanent = "",
					recipeAndParamPermanent = content_card.makeRecipeAndParam(Content,
						{ entityId = params.entityId, gameCtx = params.gameCtx }),
					gameCtx = params.gameCtx,
					showOnRightSide = params.showCalloutOnRightSide,
				},
			}
		end)
		-- guard logged it; an empty layout, not nil (a recipe's root is a layout)
		if not ok then return builtin.BoxLayout{ orientation = V, children = {} } end
		return result
	end)
	return m
end

-- The engine loads *.script.lua resources by calling data().
function data()
	if not module then
		local ok, result = pcall(build)
		if not ok then
			-- print, as guard.lua: the line must reach stdout.txt
			pcall(print, "[BHP] error could not start: " .. tostring(result))
			-- and for the e2e's errors command, when diag.lua loads
			pcall(function()
				require("hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua").error("load town section", result)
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
