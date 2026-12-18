-- The widths of strings.json's text, language by language, as
-- section.textWidth counts them:
--   luajit tests/i18n_widths.lua <lang>...   (tools/i18n_check.py runs it)
-- or, from the tests: local W = dofile(root .. "/tests/i18n_widths.lua")
--   W.check(all, lang, section) -> problems, notes
-- problems: a tooltip line past TIP_MAX at the tooltip's small font (the
-- game does not wrap a tooltip; past 800 it runs off [計測]).
-- notes: a text much wider than its English (the translators' aim, not a
-- failure: the layout tests in tests/run_game.lua say whether it fits).
-- Not for Japanese, Korean and Chinese: textWidth counts their characters
-- a full em each, so the ratio says little there.

local W = {}

-- base's tooltip font at the font setting small (font-scale-tooltip:
-- 14, 17 and 19 at small, medium and large [ソース, font_scaling.css.lua])
W.TIP_PX = 14
W.TIP_MAX = 800
-- the aim for a translation's width against its English
W.RATIO = 1.3
W.CJK = { ja = true, ko = true, zh_CN = true, zh_TW = true }

-- the keys whose text is a tooltip (meta.tooltip, the settings' tooltip)
function W.isTip(key)
	return type(key) == "string" and key:find("TIP", 1, true) ~= nil
end

local function lines(s)
	local out = {}
	for l in (tostring(s or "") .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = l end
	return out
end

local function widest(section, s, px)
	local w = 0
	for _, l in ipairs(lines(s)) do w = math.max(w, section.textWidth(l, px)) end
	return w
end
W.widest = widest

-- A tooltip line's limit: TIP_MAX, or the widest line of en and ja of the
-- same key when one is already wider (the settings' tooltip of the trace
-- log and the stop order's tooltip were: a translation may be as wide as
-- them, not wider)
function W.tipLimit(all, key, section)
	local lim = W.TIP_MAX
	for _, ref in ipairs({ "en", "ja" }) do
		local t = all[ref] and all[ref][key]
		if type(t) == "string" then lim = math.max(lim, widest(section, t, W.TIP_PX)) end
	end
	return lim
end

-- The problems and notes of one language, each "<lang> <key>: <what>",
-- sorted by key.
function W.check(all, lang, section)
	local problems, notes = {}, {}
	local tr, en = all[lang], all.en or {}
	if type(tr) ~= "table" then return { lang .. " -: no block for the language" }, notes end
	local keys = {}
	for k in pairs(tr) do keys[#keys + 1] = k end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local v = tr[k]
		if type(v) == "string" then
			if W.isTip(k) then
				local lim = W.tipLimit(all, k, section)
				for i, l in ipairs(lines(v)) do
					local w = section.textWidth(l, W.TIP_PX)
					if w > lim then
						problems[#problems + 1] = ("%s %s: tooltip line %d is %d wide at %d px, past %d: %s")
							:format(lang, k, i, w, W.TIP_PX, lim, l)
					end
				end
			end
			if lang ~= "en" and not W.CJK[lang] and type(en[k]) == "string" then
				local e, w = widest(section, en[k], 14), widest(section, v, 14)
				if e > 0 and w > e * W.RATIO then
					notes[#notes + 1] = ("%s %s: %d wide, en %d (%.2f x)"):format(lang, k, w, e, w / e)
				end
			end
		end
	end
	return problems, notes
end

-- as a script: luajit tests/i18n_widths.lua <lang>...
if select("#", ...) > 0 then
	local root = (arg and arg[0] or "tests/i18n_widths.lua"):match("^(.*)/tests/[^/]*$") or "."
	local loaders = package.loaders or package.searchers
	table.insert(loaders, 2, function(name)
		local rel = name:match("^hummer_bus_hub_planner::/(.*)$")
		if rel then return assert(loadfile(root .. "/content/" .. rel)) end
	end)
	local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
	local json = dofile(root .. "/tests/json.lua")
	local all = json.read(root .. "/strings.json")
	local bad = 0
	for _, lang in ipairs({ ... }) do
		local problems, notes = W.check(all, lang, section)
		for _, p in ipairs(problems) do print("PROBLEM " .. p) end
		for _, n in ipairs(notes) do print("NOTE " .. n) end
		bad = bad + #problems
	end
	os.exit(bad == 0 and 0 or 1)
end

return W
