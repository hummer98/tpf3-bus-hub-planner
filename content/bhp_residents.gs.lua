-- Bus Hub Planner: registers the GUI script that runs all game long
-- (bhp_residents.script.lua; it kept the residents' record of spec 11.21
-- until spec 11.42 took the stop info down). The planner itself is a
-- window of react recipes and runs only while open; this runs with it
-- closed, so it is a guiUpdate, registered here as other mods register
-- theirs (remote_probe's remote.gs.lua). No game script: it reads and
-- writes the GUI side only (api.gui.game's save data).
-- Never rename or move this file or the script: a save names its scripts by
-- their resource names (the remote probe's note on its own file).
function data()
	return {
		guiUpdateScript = { fileName = "bhp_residents.script@guiUpdate" },
	}
end
