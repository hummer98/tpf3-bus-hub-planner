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

local M = {}

-- the key of this dialog in the window container (one at a time)
M.KEY = "hummer_bus_hub_planner.replace"

local function recipe()
	local ok, d = pcall(ug_require, "::/gui/menu/dialog_react_util.tl")
	if ok and type(d) == "table" and d.DialogWindow then return d.DialogWindow end
	read.log("dialog", "dialog_react_util not loaded: " .. tostring(d))
	return nil
end

-- the dialog shown: { d, confirm, windows }; nil once closed
local current = nil

-- Closes the dialog this module shows (the planner closing or opening
-- again: its "入れ替える" must not act on a window that is gone). windows:
-- the window api, else the one it was opened on. Nothing when none shown.
function M.close(windows)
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
	local ok, err = pcall(function()
		pcall(windows.removeWindow, r, M.KEY)
		windows.addWindow(r, M.KEY, {
			x = 0.5, y = 0.5,
			windowTitle = d.title,
			displayText = d.text,
			-- the window's own close (a click outside it, Esc): as "やめる"
			onClose = function()
				if current == me then current = nil end
				pcall(windows.removeWindow, r, M.KEY)
			end,
			choices = {
				{ text = d.ok, isSecondary = true, onClick = function() me.confirm() end },
				{ text = d.cancel },
			},
			-- Esc presses "やめる"
			onBackChoiceIndex = 2,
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

-- the notice shown: { d, windows }; nil once closed
local notice = nil

-- Closes the notice (its 閉じる, the planner closing, the e2e's
-- dialogclose). true when one was shown.
function M.closeNotice(windows)
	local c = notice
	notice = nil
	if not c then return false end
	local r = recipe()
	local w = windows or c.windows
	if w and r then pcall(w.removeWindow, r, M.NOTICE_KEY) end
	return true
end

-- Opens the notice d ({ title, text, close }) on the window api windows,
-- in place of one shown. true when it went up; false and why when not.
function M.openNotice(windows, d)
	if type(d) ~= "table" then return false, "no dialog" end
	local r = recipe()
	if not windows or not r then return false, "no window container or dialog window" end
	local me = { d = d, windows = windows }
	local ok, err = pcall(function()
		pcall(windows.removeWindow, r, M.NOTICE_KEY)
		windows.addWindow(r, M.NOTICE_KEY, {
			x = 0.5, y = 0.5,
			windowTitle = d.title,
			displayText = d.text,
			-- 閉じる, Esc and a click outside: base calls onClose first
			-- (dialog_react_util.tl 89-94) and nothing else is done
			onClose = function()
				if notice == me then notice = nil end
				pcall(windows.removeWindow, r, M.NOTICE_KEY)
			end,
			choices = { { text = d.close } },
			onBackChoiceIndex = 1,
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

function M._reset()
	current = nil
	notice = nil
end

return M
