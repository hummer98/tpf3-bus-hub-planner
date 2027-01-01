-- Bus Hub Planner: the trams' consist window (consist_picker/, which knows
-- nothing of the planner) on the planner: what there is to choose from, and
-- what a choice does.
local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
local consistMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist.lua"
local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
local window = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/window.lua"

local M = { window = window }

-- p: { react, builtin, T, planner() (the planner drawn: { m, refresh }; nil:
-- none), gameCtx() }
function M.make(p)
	local function m()
		local now = p.planner()
		return now and now.m or nil
	end
	local host = {}
	function host.view()
		local now = m()
		local c = now and now.consists and now.consists.tram
		if not c then return nil end
		local running, quiet = {}, nil
		for _, row in ipairs(c.list) do
			local r = { key = row.key, models = row.models }
			for _, k in ipairs({ "reversed", "groups", "mu" }) do r[k] = type(row.sample) == "table" and row.sample[k] or nil end
			if row.quietest then quiet = r elseif not row.pick then running[#running + 1] = r end
		end
		-- (the quietest on sale stands in while none runs; not when a vehicle
		-- did not read, which may be one that runs)
		local onSale = #running == 0 and not now.consists.readErr
		if onSale then running[1] = quiet end
		local saved = type(now.saved) == "table" and now.saved or { list = {}, read = false }
		return { saved = saved.list, savedRead = saved.read == true, running = running, onSale = onSale, note = p.T("BHP_NO_TRAM_CONSIST"),
			chosen = c.chosen, once = now.consistOnce, blocked = model.editBlocked(now), year = now.year or 0, scale = now.fontScale,
			can = function(key) return consistMod.find(c.list, key) ~= nil end }
	end
	function host.print()
		local now = m()
		if not now then return "" end
		return table.concat({ tostring(now), tostring(now.consistsRev), tostring(model.editBlocked(now)), tostring(now.year),
			tostring(now.fontScale) }, "|")
	end
	local function on(fn, none)
		return function(...)
			local now = m()
			if not now then return none, "busy" end
			return fn(now, ...)
		end
	end
	host.choose = on(function(now, key) return model.chooseConsist(now, "tram", key) end, false)
	host.chooseOnce = on(model.chooseOnce, false)
	host.save = on(model.saveTram, nil)
	host.remove = on(model.removeTram, false)
	host.held = on(model.savedHeld, false)
	host.reread = on(model.rereadSaved)
	function host.changed()
		local now = p.planner()
		if now and now.refresh then now.refresh() end
	end
	return window.make({ react = p.react, builtin = p.builtin, guard = guard, T = function(key, params) return p.T("BHP_" .. key, params) end,
		text = { width = section.textWidth, fit = section.fit, fonts = section.fonts }, money = present.money, log = read.log,
		windows = function() return p.gameCtx().windowContainer:get():getApi() end, host = host })
end

return M
