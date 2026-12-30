-- Bus Hub Planner: the window "Planner settings" (spec 11.90), opened by the
-- gear at the right end of the row beside the tabs (ui.lua coverRow). Not in
-- the title bar: a window given a header is left out by a mod that adds a
-- minimise button to the windows, and the planner would lose it.
--
-- One window, kept out of the planner's model, which is replaced when the
-- lines are read again. It goes with the planner.
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
local settings = require "hummer_bus_hub_planner::/gui/bus_hub_planner/settings.lua"

local M = {}

M.WINDOW_ID = "hummer_bhp.settings"

-- the window up: { serial, windows }; nil: none
local shown = nil
local serial = 0

function M._reset() shown, serial = nil, 0 end

-- What the window shows: its cards, each a heading and its items (settings.
-- ITEMS' keys): the item's words, its grey line, its choices in order (label:
-- a string's key, km for a distance; icon: section.ICON's), min: the least
-- width of a choice (UI px, the mock's 90 and 150 screen px)
M.CARDS = {
	{ title = "BHP_SET_SEC_BUY", items = {
		{ key = "fardepot", name = "BHP_SET_FARDEPOT", note = "BHP_SET_FARDEPOT_NOTE", min = 60,
			choices = { { value = "1", km = 1 }, { value = "2", km = 2 }, { value = "5", km = 5 },
				{ value = "none", label = "BHP_SET_NONE" } } },
	} },
	{ title = "BHP_SET_SEC_GROUPS", items = {
		{ key = "grow", name = "BHP_SET_GROW", note = "BHP_SET_GROW_NOTE", min = 100,
			choices = { { value = "loop1", label = "BHP_SET_LOOP1" }, { value = "p2p", label = "BHP_SET_STAY" } } },
		{ key = "turn", name = "BHP_SET_TURN", note = "BHP_SET_TURN_NOTE", min = 100,
			choices = { { value = "cw", label = "BHP_SET_CW", icon = "lane_cw" },
				{ value = "ccw", label = "BHP_SET_CCW", icon = "lane_ccw" } } },
	} },
}
M.ICON = 18

function M.word(T, c)
	if c.km then return T("BHP_SET_KM", { n = string.format("%d", c.km) }) end
	return T(c.label)
end

-- An item's row in the language and the fonts drawn (F: section.fonts): w,
-- the width of its choices' buttons (one for all, as the widest word needs),
-- and stacked: its words do not fit beside them and go on a line of their own.
function M.row(T, item, F)
	local w = item.min
	for _, c in ipairs(item.choices) do
		local need = section.textWidth(M.word(T, c), F.annotation) + 2 * section.SEG_PAD_X
			+ (c.icon and M.ICON + section.GAP_TIGHT or 0)
		if need > w then w = need end
	end
	w = math.min(w, section.SET_W_MAX, math.floor(section.INNER / #item.choices))
	local left = section.INNER - section.GAP - w * #item.choices
	return { w = w, stacked = section.textWidth(T(item.name), F.body) > left }
end

function M.isOpen() return shown ~= nil end

-- ctx: { react, builtin, T, sectionOf (ui.lua's: a heading and its card),
-- planner() (the planner drawn: { m, refresh }; nil: none), gameCtx() (the
-- open planner's), blocked(m) and change(m, key, value) (model.settingsBlocked,
-- model.setSetting) }
function M.make(ctx)
	local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
	local react, builtin, T = ctx.react, ctx.builtin, ctx.T
	local V = builtin.type.Orientation.Vertical
	local S = {}

	local function text(s, class)
		return builtin.TextView{ meta = { class = class }, text = tostring(s or "") }
	end

	local Window

	-- Closes the window. true when one was open. Main thread.
	function S.close()
		local w = shown
		shown = nil
		if not w then return false end
		guard.call("close settings", function() w.windows.removeAllWindows(Window) end)
		return true
	end

	-- The gear pressed: the window, in front when it is up already. Main
	-- thread. Returns whether it is up.
	function S.open()
		local ok = guard.call("open settings", function()
			local windows = ctx.gameCtx().windowContainer:get():getApi()
			if not shown then
				serial = serial + 1
				shown = { serial = serial, windows = windows }
				windows.addSingletonWindow(Window, { serial = serial })
			end
			windows.moveSingletonWindowToFront(Window)
		end)
		if not ok then shown = nil end
		return ok
	end

	-- Whether a change would be refused now; with no planner there is no plan
	-- to follow it.
	local function blocked()
		local p = ctx.planner()
		return p == nil or p.m == nil or ctx.blocked(p.m)
	end
	-- One item set (value), or all put back (key nil). Returns whether it
	-- changed, and why not.
	function S.change(key, value)
		local p = ctx.planner()
		if not p or not p.m then return false, "busy" end
		local changed, why = ctx.change(p.m, key, value)
		if changed then p.refresh() end
		return changed, why
	end

	-- the buttons' own functions, for the tests
	S.press = {}

	local H = builtin.type.Orientation.Horizontal
	local AUTOFIT = nil
	pcall(function() AUTOFIT = builtin.type.ImageViewScaling.AutoFit end)
	local function hbox(children) return builtin.BoxLayout{ orientation = H, children = children } end
	local function part(class, children) return builtin.Component{ meta = { class = class }, layout = hbox(children) } end

	-- An item's choices. While they cannot be changed (off) each is drawn as
	-- the planner's refused segments are: grey, its tooltip says why, a press
	-- does nothing.
	local function choices(item, row, off, redraw)
		local en, buttons, at = nil, {}, 1
		if off then en = false end
		for i, c in ipairs(item.choices) do
			if c.value == settings.get(item.key) then at = i end
			local word = builtin.TextView{ meta = { class = "bhp-text, bhp-seg-word, font-scale-annotation", enabled = en },
				text = tostring(M.word(T, c)) }
			local path = c.icon and section.icon(c.icon)
			buttons[i] = { meta = off and { class = "disabled", tooltip = T("BHP_TIP_BUSY") } or {},
				content = path and part("bhp-set-turn", { builtin.ImageView{ meta = { class = "bhp-set-icon", enabled = en },
					path = path, scaling = AUTOFIT }, word }) or word }
		end
		local pick = guard.wrap("setting " .. item.key, function(i)
			if off or not item.choices[i] then return end
			S.change(item.key, item.choices[i].value)
			redraw()
		end)
		S.press[item.key] = pick
		return builtin.ToggleButtonGroup{ meta = { class = "bhp-seg, bhp-set-seg, bhp-setw-" .. string.format("%d", row.w) },
			buttons = buttons, selected = at, onValueChange = pick }
	end

	local Content = react.RegisterRecipe("BhpSettings", function(p)
		local rev = react.useState(0)
		local function redraw() rev:set(rev:old() + 1) end
		-- what is drawn: another when a build or a question begins or ends, or
		-- the e2e changes a value, none of which is a press here
		local drawn = react.useRef(nil)
		local function look()
			local out = { tostring(blocked()) }
			for _, it in ipairs(settings.ITEMS) do out[#out + 1] = tostring(settings.get(it.key)) end
			return table.concat(out, "|")
		end
		drawn:set(look())
		react.onStepTimer(guard.wrap("step BhpSettings", function()
			if look() ~= drawn:get() then redraw() end
		end), 0.25, false)
		-- taken away from outside (another mod, the game): no onClose comes
		react.onUnmount(guard.wrap("unmount BhpSettings", function()
			if shown and shown.serial == p.serial then shown = nil end
		end))
		local ok, out = guard.call("render BhpSettings", function()
			local off = blocked()
			local pl = ctx.planner()
			local F = section.fonts(pl and pl.m and pl.m.fontScale)
			local kids = {}
			for _, card in ipairs(M.CARDS) do
				local rows = {}
				for i, item in ipairs(card.items) do
					if i > 1 then rows[#rows + 1] = part("bhp-sep", {}) end
					local row = M.row(T, item, F)
					local name = text(T(item.name), "bhp-text, font-scale-body")
					if row.stacked then
						rows[#rows + 1] = part("bhp-srow", { name })
						rows[#rows + 1] = part("bhp-srow", { part("bhp-spacer", {}), choices(item, row, off, redraw) })
					else
						rows[#rows + 1] = part("bhp-srow", { name, part("bhp-spacer", {}), choices(item, row, off, redraw) })
					end
					rows[#rows + 1] = part("bhp-srow", { text(T(item.note), "bhp-text, bhp-note, bhp-wrap, font-scale-annotation") })
				end
				kids[#kids + 1] = ctx.sectionOf(T(card.title), rows)
			end
			local en = nil
			if off then en = false end
			S.press.reset = guard.wrap("setting reset", function()
				if off then return end
				S.change(nil)
				redraw()
			end)
			kids[#kids + 1] = part("bhp-srow, bhp-set-foot", { part("bhp-spacer", {}),
				builtin.Button{ meta = { class = "bhp-ew, secondary" .. (off and ", disabled" or ""),
						tooltip = off and T("BHP_TIP_BUSY") or nil },
					content = builtin.TextView{ meta = { class = "bhp-text, font-scale-annotation", enabled = en },
						text = T("BHP_SET_RESET") }, onClick = S.press.reset } })
			return builtin.BoxLayout{ orientation = V, children = kids }
		end)
		return ok and out or builtin.BoxLayout{ orientation = V,
			children = { text(T("BHP_UI_ERROR", { why = guard.shortError(out) }), "bhp-text, bhp-message") } }
	end)

	Window = react.RegisterWrapperRecipe("BhpSettingsWindow", builtin.Window, function(p)
		return builtin.Window{ meta = { class = "bhp-settings" }, id = M.WINDOW_ID, title = T("BHP_SET_TITLE"),
			closable = true, movable = true, onClose = guard.wrap("close BhpSettings", S.close),
			content = builtin.BoxLayout{ orientation = V, children = { Content{ serial = p.serial } } }, initialX = 0.5, initialY = 0.5, autoFocusOnBecomingVisible = true }
	end)
	S.Window = Window

	return S
end

return M
