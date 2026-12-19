-- Bus Hub Planner: the GUI script registered by bhp_residents.gs.lua.
-- guiUpdate runs on every frame of the game, the planner's window open or
-- not. It kept the residents' record (spec 11.21) until the stop info that
-- used it was taken down (spec 11.42); the record is kept no
-- more and its save data key (hummer_bus_hub_planner.residents) is neither
-- written nor removed.
-- What it does now: the mod setting below, and the occupancy record (spec
-- 11.40: every bus and tram line all game long;
-- the work is in gui/bus_hub_planner/occgui.lua). A module that does not
-- load logs one line and leaves the frame alone. The file keeps its name:
-- a save names its scripts by their resource names.
-- the mod setting "write the record to the log" (trace.lua): read here,
-- where getModParams is, and left in the GUI save data for the planner's
-- own Lua state, which has none
-- and whether Age of Mobility ages vehicles (spec 11.67, lifespan.lua),
-- left there the same way
local trace = nil
local lifespan = nil
local occgui = nil
local failed = false

local script = {}

function script.guiUpdate()
	if trace == nil then
		local ok, t = pcall(require, "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua")
		trace = ok and t or false
	end
	-- (nothing after the setting is known: one table lookup a frame)
	if trace then pcall(trace.pollSetting, true) end
	if lifespan == nil then
		local ok, l = pcall(require, "hummer_bus_hub_planner::/gui/bus_hub_planner/lifespan.lua")
		lifespan = ok and l or false
	end
	-- (nothing after it is written once: one table lookup a frame)
	if lifespan then pcall(lifespan.relay) end
	if failed then return end
	if not occgui then
		local ok, o = pcall(require, "hummer_bus_hub_planner::/gui/bus_hub_planner/occgui.lua")
		if not ok then
			failed = true
			pcall(print, "[BHP] error occupancy record could not start: " .. tostring(o))
			return
		end
		occgui = o
	end
	-- (guarded inside: an error of a frame is counted there)
	pcall(occgui.update)
end

function data()
	return script
end
