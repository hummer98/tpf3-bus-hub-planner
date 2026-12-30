-- Bus Hub Planner: the confirmation of "入れ替え" (spec 3.7). Base's dialog
-- window (gui/menu/dialog_react_util.tl DialogWindow, as the pause menu's
-- "Quit Game" asks, pause_menu.tl 22-52) [ソース], opened under its own
-- key with the window container's addWindow / removeWindow (base's entity
-- windows, view_manager.tl 336, 401 [ソース]), so closing it leaves other
-- mods' and base's dialogs of the same recipe alone (removeAllWindows
-- would close them). Its text is one TextView
-- (no colour). "入れ替える" left, "やめる" right and the one Enter and Esc
-- press (the first choice that is not secondary takes the focus; base's
-- pause menu has its "Cancel" so); a click outside closes it (base's
-- closeOnPressOutside) and does nothing.
-- Main thread only (a click's callback). Base's module is read when a
-- dialog opens, not when this loads.
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"

local M = {}

-- the key of this dialog in the window container (one at a time)
M.KEY = "hummer_bus_hub_planner.replace"

local function recipe()
	local ok, d = pcall(ug_require, "::/gui/menu/dialog_react_util.tl")
	if ok and type(d) == "table" and d.DialogWindow then return d.DialogWindow end
	read.log("dialog", "dialog_react_util not loaded: " .. tostring(d))
	return nil
end

-- A dialog's window may go with no onClose (removeAllWindows of base's dialogs
-- by another mod [ソース]), and count as up for ever. This gives base's
-- makeContent for it: an empty part, only to hear of its end (fn, also after an
-- onClose). An error in it would fail the game's GUI step, as it is called in
-- the body of base's recipe, and base takes no nil here. nil when base's parts
-- are not there: the dialog goes up without it.
-- warn: a text to draw there, yellow over the dialog's own (nil: none).
local function onGone(what, fn, warn)
	local ok, builtin = pcall(ug_require, "::/gui/main/builtin.lua")
	if not ok or type(builtin) ~= "table" then
		read.log("dialoghook", "a dialog taken away by another mod is not heard of: " .. tostring(builtin), "warn",
			{ what = "the empty part of " .. what, got = tostring(builtin) })
		return nil
	end
	return function()
		pcall(function() ug_require("::/gui/main/react.lua").onUnmount(guard.wrap("unmount " .. what, fn)) end)
		local okP, part = pcall(function()
			if warn then return builtin.TextView{ meta = { class = "font-scale-body, bhp-dialog-warn" }, text = warn } end
			return builtin.Component{ meta = { class = "bhp-dialog-hook" }, layout = builtin.BoxLayout{
				orientation = builtin.type.Orientation.Horizontal, children = {} } }
		end)
		if okP and part ~= nil then return part end
		read.log("dialogpart", "a dialog's " .. (warn and "warning not drawn as such, a plain text" or "empty part not made, an empty text") .. " instead: " .. tostring(part), "warn",
			{ what = "the empty part of " .. what, got = tostring(part) })
		return builtin.TextView{ text = warn or "" }
	end
end

-- the dialog shown: { d, confirm, windows }; nil once closed
local current = nil

-- Closes the dialog this module shows (the planner closing or opening
-- again: its "入れ替える" must not act on a window that is gone). windows:
-- the window api, else the one it was opened on. Nothing when none shown.
function M.close(windows)
	M.closeAsks(windows)
	local c = current
	current = nil
	if not c then return end
	local r = recipe()
	local w = windows or c.windows
	if w and r then pcall(w.removeWindow, r, M.KEY) end
end

-- Opens the dialog d (model.replaceDialog's: title, text, ok, cancel) on
-- the window api windows; onOk() runs once when "入れ替える" is pressed.
-- true when the window went up; false and why when not (no window api,
-- base's dialog not found, the call failed): the caller says so and
-- replaces nothing (the spec: no other form is made).
function M.open(windows, d, onOk)
	if type(d) ~= "table" then return false, "no dialog" end
	local r = recipe()
	if not windows or not r then return false, "no window container or dialog window" end
	local me = { d = d, windows = windows }
	me.confirm = function()
		if me.done then return false end
		me.done = true
		if current == me then current = nil end
		if type(onOk) == "function" then pcall(onOk) end
		return true
	end
	local function gone() if current == me then current = nil end end
	local ok, err = pcall(function()
		pcall(windows.removeWindow, r, M.KEY)
		windows.addWindow(r, M.KEY, {
			x = 0.5, y = 0.5,
			windowTitle = d.title,
			displayText = d.text,
			-- the window's own close (a click outside it, Esc): as "やめる"
			onClose = function()
				gone()
				pcall(windows.removeWindow, r, M.KEY)
			end,
			choices = {
				{ text = d.ok, isSecondary = true, onClick = function() me.confirm() end },
				{ text = d.cancel },
			},
			-- Esc presses "やめる"
			onBackChoiceIndex = 2,
			makeContent = onGone("replace", gone),
		})
	end)
	if not ok then
		read.log("dialog:" .. tostring(err), "replace dialog not shown: " .. tostring(err))
		return false, tostring(err)
	end
	current = me
	return true
end

-- what is shown: d or nil (the tests)
function M.shown()
	return current and current.d or nil
end

-- "入れ替える" pressed (the tests): false when no dialog is open
-- As base's button does: its window first (dialog_react_util.tl 81-84,
-- onClose then the choice's onClick [ソース 40464]), then 入れ替える.
function M.confirm()
	local c = current
	if not c then return false end
	local r = recipe()
	if c.windows and r then pcall(c.windows.removeWindow, r, M.KEY) end
	return c.confirm()
end

------------------------------------------------------------------------
-- The result of a press that failed or did only part of what was asked:
-- the same base dialog under a key of
-- its own (the replace confirmation can be up at the same time: it opens
-- the replace, whose failure opens this), with the text and one
-- "閉じる" (Enter, Esc and a click outside close it too). No other
-- choice: a hand to press is added later, one at a time, when one is
-- wanted.

M.NOTICE_KEY = "hummer_bus_hub_planner.notice"

-- the notice shown: { d, windows, onClosed }; nil once closed
local notice = nil

local function noticeClosed(me)
	if type(me.onClosed) ~= "function" then return end
	local ok, err = pcall(me.onClosed)
	if not ok then read.log("noticeclosed:" .. tostring(err), "after the notice was closed: " .. tostring(err)) end
end

-- Closes the notice (its 閉じる, the planner closing, the e2e's
-- dialogclose). true when one was shown. quiet: its onClosed is not told
-- (the planner goes with it).
function M.closeNotice(windows, quiet)
	local c = notice
	notice = nil
	if not c then return false end
	local r = recipe()
	local w = windows or c.windows
	if w and r then pcall(w.removeWindow, r, M.NOTICE_KEY) end
	if not quiet then noticeClosed(c) end
	return true
end

-- Opens the notice d ({ title, text, close }) on the window api windows,
-- in place of one shown. true when it went up; false and why when not.
-- onClosed(): run once the player closed it (nil: nothing).
function M.openNotice(windows, d, onClosed)
	if type(d) ~= "table" then return false, "no dialog" end
	local r = recipe()
	if not windows or not r then return false, "no window container or dialog window" end
	local me = { d = d, windows = windows, onClosed = onClosed }
	-- gone from the screen, however: once, and not when another took its place
	local function gone()
		if notice ~= me then return end
		notice = nil
		noticeClosed(me)
	end
	local ok, err = pcall(function()
		pcall(windows.removeWindow, r, M.NOTICE_KEY)
		windows.addWindow(r, M.NOTICE_KEY, {
			x = 0.5, y = 0.5,
			windowTitle = d.title,
			displayText = d.text,
			-- 閉じる, Esc and a click outside: base calls onClose first
			-- (dialog_react_util.tl 89-94) and nothing else is done
			onClose = function()
				pcall(windows.removeWindow, r, M.NOTICE_KEY)
				gone()
			end,
			choices = { { text = d.close } },
			onBackChoiceIndex = 1,
			-- (gone unheard, the question waiting behind it would never come
			-- up, and the plan stay shut for it, spec 11.91)
			makeContent = onGone("notice", gone),
		})
	end)
	if not ok then
		read.log("notice:" .. tostring(err), "notice dialog not shown: " .. tostring(err))
		return false, tostring(err)
	end
	notice = me
	return true
end

-- the notice shown: d or nil (the tests, the e2e's state)
function M.noticeShown()
	return notice and notice.d or nil
end

------------------------------------------------------------------------
-- A question asked before something is done, with its own answer to wait for:
-- the same base dialog under a key of its own, what it asks to do left and
-- "やめる" right, which Enter and Esc press. Two of them: a purchase at a far
-- depot (spec 11.83) and buses and trams switched on running lines (11.87).

M.FAR_KEY = "hummer_bus_hub_planner.fardepot"
M.SWITCH_KEY = "hummer_bus_hub_planner.switch"

-- the questions shown, by key: { key, d, windows, onAnswer, done, gone }
local asks = {}

local function answer(me, yes)
	if me.done then return false end
	me.done = true
	if asks[me.key] == me then asks[me.key] = nil end
	local ok, err = pcall(me.onAnswer, yes)
	if not ok then
		read.log("answer:" .. me.key .. ":" .. tostring(err), "a question's answer stopped on an error: " .. tostring(err),
			"warn", { what = "the answer to " .. me.key, got = tostring(err) })
	end
	return true
end

-- Closes the questions with no answer (the planner closing or opening
-- again: nothing is done from a window that is gone).
function M.closeAsks(windows)
	for _, key in ipairs({ M.FAR_KEY, M.SWITCH_KEY }) do
		local c = asks[key]
		asks[key] = nil
		if c then
			c.done = true
			local r = recipe()
			local w = windows or c.windows
			if w and r then pcall(w.removeWindow, r, key) end
		end
	end
end

-- Opens the question d ({ title, text, ok, cancel }) under key on the window
-- api windows. onAnswer(yes) runs once, however it is closed. Base calls a
-- button's onClose before its onClick, the other way round for Esc, and
-- onClose alone for a click outside (dialog_react_util.tl 18-35, 81-86
-- [ソース, build 40464]): so onClose is no answer by itself, and is taken for
-- "やめる" only when no button's came with it. later(fn): runs fn once that
-- click is over; M.settleAsks does it when later could not.
-- extra(me): more of base's params for the dialog (nil: none).
-- modal: the window container's fourth argument (nil: not).
-- true when it went up; false and why when not.
local function openAsk(key, windows, d, onAnswer, later, extra, modal)
	if type(d) ~= "table" then return false, "no dialog" end
	local r = recipe()
	if not windows or not r then return false, "no window container or dialog window" end
	local me = { key = key, d = d, windows = windows, onAnswer = onAnswer }
	-- (gone with no answer yet)
	me.lost = function()
		if me.done or me.gone then return end
		me.gone = true
		pcall(later, function() answer(me, false) end)
	end
	me.close = function()
		pcall(windows.removeWindow, r, key)
		me.lost()
	end
	me.choices = {
		{ text = d.ok, isSecondary = true, onClick = function() answer(me, true) end },
		{ text = d.cancel, onClick = function() answer(me, false) end },
	}
	local ok, err = pcall(function()
		local params = {
			x = 0.5, y = 0.5,
			windowTitle = d.title,
			displayText = d.text,
			onClose = me.close,
			choices = me.choices,
			onBackChoiceIndex = 2,
		}
		for k, v in pairs(extra and extra(me) or {}) do params[k] = v end
		pcall(windows.removeWindow, r, key)
		windows.addWindow(r, key, params, modal)
	end)
	if not ok then return false, tostring(err) end
	asks[key] = me
	return true
end
-- d.warn: a warning over its text (nil: none).
function M.openSwitch(windows, d, onAnswer, later)
	return openAsk(M.SWITCH_KEY, windows, d, onAnswer, later, function(me)
		local make = onGone("switch", me.lost, d.warn)
		-- (with no part of its own the warning goes before the text)
		return { makeContent = make, displayText = d.warn and not make and d.warn .. "\n" .. d.text or nil }
	end)
end

-- How far down the far depot's question is: over the screen's middle, where
-- "Show depot" brings the depot (spec 11.91 4) [仮, an e2e's picture tells].
M.FAR_Y = 0.22

-- The rows of d (model.farDialog) for the dialog's body: each its text and
-- "Show depot" right of it. All texts are made before; only parts here.
local function farRows(builtin, d, onShow)
	local H, V = builtin.type.Orientation.Horizontal, builtin.type.Orientation.Vertical
	local width = section.farRowClass(section.farRow(d.show, d.scale).text)
	local rows = {}
	for i, row in ipairs(d.rows) do
		rows[i] = builtin.Component{ meta = { class = "bhp-fardepot-row" }, layout = builtin.BoxLayout{ orientation = H, children = {
			builtin.TextView{ meta = { class = "font-scale-body, " .. width }, text = row.text },
			builtin.Button{ meta = { class = "bhp-fardepot-show, secondary" },
				content = builtin.TextView{ meta = { class = "font-scale-body, bhp-fardepot-label" }, text = d.show },
				onClick = guard.wrap("click show far depot", function() onShow(row.index) end) },
		} } }
	end
	return builtin.ScrollArea{ meta = { class = "bhp-fardepot-rows" }, content = builtin.Component{
		meta = { class = "bhp-fardepot-col" }, layout = builtin.BoxLayout{ orientation = V, children = rows } } }
end

-- The question about a far depot (d: model.farDialog's). onShow(index): "Show
-- depot" of that row. A click outside does not close it, as the player looks
-- at the depot on the map meanwhile. modal is to keep the windows under it from
-- the mouse (base's main_menu.tl 735-770 has the two together [ソース 40464];
-- what it does in play is not known [推測], so model.editBlocked refuses too).
function M.openFar(windows, d, onAnswer, later, onShow)
	return openAsk(M.FAR_KEY, windows, d, onAnswer, later, function(me)
		local react = ug_require "::/gui/main/react.lua"
		local builtin = ug_require "::/gui/main/builtin.lua"
		return {
			y = M.FAR_Y,
			closeOnPressOutside = false,
			-- Called in the body of base's recipe, at each draw: an error in it
			-- would fail the game's GUI step, so it gives the whole text then.
			makeContent = function()
				-- The window may go with no onClose (removeAllWindows of base's
				-- dialogs by another mod [ソース]): "やめる", or the planner would
				-- wait for an answer to a question nobody sees.
				pcall(function() react.onUnmount(guard.wrap("unmount far depot", me.lost)) end)
				local ok, out = pcall(farRows, builtin, d, onShow)
				if ok then return out end
				read.log("fardepotrows", "the far depot's rows are not drawn, its text instead: " .. tostring(out), "warn",
					{ what = "drawing the rows with Show depot", n = #d.rows, got = tostring(out) })
				return builtin.TextView{ meta = { class = "font-scale-body, bhp-fardepot-full" }, text = d.full }
			end,
		}
	end, true)
end

-- A question whose window is gone with no button pressed: "やめる". The
-- window's step calls it, should later never have run.
function M.settleAsks()
	for _, key in ipairs({ M.FAR_KEY, M.SWITCH_KEY }) do
		local c = asks[key]
		if c and c.gone then answer(c, false) end
	end
end

-- the question shown: d or nil (the e2e's state, the tests)
local function shownAsk(key)
	local c = asks[key]
	return c and not c.gone and c.d or nil
end
function M.farShown() return shownAsk(M.FAR_KEY) end
function M.switchShown() return shownAsk(M.SWITCH_KEY) end

-- A button of the question pressed as base does it, its window first (the
-- e2e's). false when none is shown.
local function pressAsk(key, yes)
	local c = asks[key]
	if not c or c.gone then return false end
	c.close()
	c.choices[yes and 1 or 2].onClick()
	return true
end
function M.pressFar(yes) return pressAsk(M.FAR_KEY, yes) end
function M.pressSwitch(yes) return pressAsk(M.SWITCH_KEY, yes) end

function M._reset()
	current = nil
	notice = nil
	asks = {}
end

return M
