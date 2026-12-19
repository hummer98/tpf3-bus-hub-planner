-- Bus Hub Planner: the react-replacement-config of the planner button in
-- the windows' action bar (bhp_jump_bar.res.lua); the work is jumpbar.lua.
-- Only that module is loaded here (not the planner): this runs before the
-- UI starts. A failure to load it leaves base's bar as it was (one line).
local module = nil

local function build()
	local m = {}
	-- base calls each config's function with no pcall (bootstrap_game.tl):
	-- nothing may raise out of it
	function m.install(replacementApi)
		local ok, err = pcall(function()
			local jumpbar = require "hummer_bus_hub_planner::/gui/bus_hub_planner/jumpbar.lua"
			jumpbar.install(replacementApi)
		end)
		if not ok then pcall(print, "[BHP] error could not install the action bar button: " .. tostring(err)) end
	end
	return m
end

-- The engine loads *.script.lua resources by calling data().
function data()
	if not module then
		local ok, result = pcall(build)
		if not ok then
			pcall(print, "[BHP] error could not start the action bar button: " .. tostring(result))
			result = {}
		end
		module = result
	end
	return module
end
