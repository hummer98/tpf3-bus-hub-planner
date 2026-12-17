-- Bus Hub Planner: keeps each town's plan in the savegame.
--
-- The game's GUI save data, under this mod's id
-- (api.gui.game.getGuiSaveData / setGuiSaveData, gui.d.tl: "Returns the GUI
-- SaveData"; the base game keeps its map filters there,
-- gui/layers/layer_hud_filter.tl). The entry is { v = "1", towns = {
-- ["<town entity>"] = "<plan text>" } } with string keys only; the plan
-- text is codec.planToText.
local codec = require "hummer_bus_hub_planner::/gui/bus_hub_planner/codec.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"

local store = {}

-- fixed: an empty id would be the base game's own save data
store.MOD_ID = "hummer_bus_hub_planner"

local function current()
	local ok, data = pcall(api.gui.game.getGuiSaveData, store.MOD_ID)
	if not ok then
		read.log("loadfail", "getGuiSaveData failed: " .. tostring(data))
		return nil
	end
	return type(data) == "table" and data or nil
end

-- The saved plan of a town, or nil.
function store.load(town)
	local data = current()
	if not data then return nil end
	local towns = nil
	pcall(function() towns = data.towns end)
	local text = nil
	if type(towns) == "table" then pcall(function() text = towns[tostring(town)] end) end
	if type(text) ~= "string" then return nil end
	local p, err = codec.planFromText(text)
	if not p then
		read.log("decode:" .. tostring(town), "saved plan of town " .. tostring(town) .. " unreadable: " .. tostring(err))
		return nil
	end
	if p.town ~= nil and p.town ~= town then return nil end
	return p
end

-- Writes a town's plan; the other towns' plans are kept.
function store.save(town, state)
	local text, err = codec.planToText(state)
	if not text then
		read.log("encode", "plan not saved: " .. tostring(err))
		return false
	end
	local towns = {}
	local data = current()
	if data then
		local okT, errT = pcall(function()
			for k, v in pairs(data.towns or {}) do
				if type(k) == "string" and type(v) == "string" then towns[k] = v end
			end
		end)
		-- (the other towns' plans would be lost by this save)
		if not okT then
			read.log("towns", "the other towns' plans not read before saving: " .. tostring(errT), "warn",
				{ what = "reading the saved towns", town = town, got = tostring(errT) })
		end
	end
	towns[tostring(town)] = text
	local ok, e = pcall(api.gui.game.setGuiSaveData, store.MOD_ID, { v = "1", towns = towns })
	if not ok then
		read.log("savefail", "setGuiSaveData failed: " .. tostring(e))
		return false
	end
	return true
end

return store
