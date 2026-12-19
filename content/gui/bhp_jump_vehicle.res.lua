-- Bus Hub Planner: the button that opens the planner from base's vehicle
-- window (bhp_jump.script.lua, jump.lua), as the town window's section
-- does from a town (bhp_town_card.res.lua). Base's own extension point of
-- that window (VehicleEowExtensionPoint); order 6: after base's
-- notifications (0) and before its first section (10), so the button is
-- seen without a scroll. Not in the map editor.
function data()
	return {
		type = "react-plugin ::VehicleEowExtensionPoint",
		data = {
			filePath = "hummer_bus_hub_planner::/gui/bhp_jump.script@VehiclePlugin",
			condition = "hummer_bus_hub_planner::/gui/bhp_jump.script@condition",
			order = 6,
		},
	}
end
