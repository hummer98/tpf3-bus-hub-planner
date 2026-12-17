-- Bus Hub Planner: a button in the game bar at the bottom of the screen
-- that opens the planner for the town at the screen's centre
-- (bhp_gamebar.script.lua, gamebar.lua). Base's own extension point of the
-- bar's info row (game_bar_widgets.tl GameBarInfoDisplayExtension), where
-- base's earnings and transported displays are; a plugin, not a
-- replacement, so the other mods' plugins there stay. order 25: after
-- base's (priority -2, order 0) and the mods' seen at 10 to 19, before
-- those at 30 and 98 (TF3 notes/gui); no priority.
function data()
	return {
		type = "react-plugin ::GameBarInfoDisplayExtension",
		data = {
			filePath = "hummer_bus_hub_planner::/gui/bhp_gamebar.script@Plugin",
			order = 25,
		},
	}
end
