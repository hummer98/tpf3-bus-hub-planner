-- Bus Hub Planner: puts the planner button into the action bar of base's
-- line, vehicle and station windows (bhp_jump_bar.script.lua, jumpbar.lua),
-- before the UI starts. A wrap, not a replacement, of the bar. Its order:
-- late, after the configs that wrap the bar at the default order or
-- early, so that this wrap is the outer one and sees the window's call of
-- the bar (a wrap above it would make this one's node itself, and the
-- windows keep the button under their titles then). The line manager's
-- button (lmbutton.lua) is installed with it; its wrap stacks with other
-- mods' in any order.
function data()
	return {
		type = "react-replacement-config",
		data = {
			filePath = "hummer_bus_hub_planner::/gui/bhp_jump_bar.script",
			doReplaceFn = "install",
			order = 100000000,
		},
	}
end
