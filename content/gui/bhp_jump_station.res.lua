-- Bus Hub Planner: the button that opens the planner from base's station
-- window (bhp_jump.script.lua, jump.lua), as the town window's section
-- does from a town (bhp_town_card.res.lua). Base's own extension point of
-- that window (StationGroupEowExtensionPoint), whose plugins come right
-- after the notifications and before the waiting rooms (station_group.tl);
-- base has none there, order 6 as in the line and vehicle windows. Also in
-- an industry window's station tab (the same content). Not in the map
-- editor.
function data()
	return {
		type = "react-plugin ::StationGroupEowExtensionPoint",
		data = {
			filePath = "hummer_bus_hub_planner::/gui/bhp_jump.script@StationPlugin",
			condition = "hummer_bus_hub_planner::/gui/bhp_jump.script@condition",
			order = 6,
		},
	}
end
