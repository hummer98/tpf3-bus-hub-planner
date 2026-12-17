-- Bus Hub Planner: the type of a stop row dragged in a group's stop list
-- (spec 3.6, 11.23; controls.DND_RES). Empty, as base's dnd_line_stop.res:
-- the row's data ({ bhp, group, stop }) goes with the drag's item.
function data()
	return {
		type = "drag_and_drop",
		data = {},
	}
end
