-- Bus Hub Planner: a section in the town window with the button that opens
-- the planner for that town (bhp_town_card.script.lua). The town window's
-- own extension point, as the base game's town sections use
-- (entity_window/town/town_eow.script.tl TownEowExtensionPoint).
function data()
	return {
		type = "react-plugin ::TownEowExtensionPoint",
		data = {
			filePath = "hummer_bus_hub_planner::/gui/bhp_town_card.script@Plugin",
			condition = "hummer_bus_hub_planner::/gui/bhp_town_card.script@condition",
			order = 70,
		},
	}
end
