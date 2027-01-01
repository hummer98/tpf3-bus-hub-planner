-- The consist picker: the question before a saved consist is deleted: base's
-- dialog window (gui/menu/dialog_react_util.tl) under a key of its own, so
-- that closing it leaves the dialogs of others alone. Main thread only; base's
-- module is read when it opens.
local confirm = {}

confirm.KEY = "hummer_consist_picker.delete"

-- the question up: { d, windows, yes }; nil: none
local up = nil

local function recipe() return ug_require("::/gui/menu/dialog_react_util.tl").DialogWindow end

-- Takes the question away with no answer. Whether one was up.
function confirm.close()
	local me = up
	up = nil
	if not me then return false end
	pcall(function() me.windows.removeWindow(recipe(), confirm.KEY) end)
	return true
end

-- Asks d ({ title, text, cancel, ok }); yes() runs when ok is pressed. Base
-- takes the window away before a button's own function runs. An error is
-- raised to the caller, who tells it.
function confirm.open(windows, d, yes)
	confirm.close()
	local me = { d = d, windows = windows, yes = yes }
	windows.addWindow(recipe(), confirm.KEY, {
		x = 0.5, y = 0.5,
		windowTitle = d.title,
		displayText = d.text,
		onClose = function()
			if up == me then confirm.close() end
		end,
		choices = { { text = d.cancel, isSecondary = true }, { text = d.ok, onClick = yes } },
		onBackChoiceIndex = 1,
	})
	up = me
end

-- The question up, or nil
function confirm.shown() return up and up.d or nil end

-- A button pressed as base does it, its window first. false: none is up.
function confirm.press(ok)
	local me = up
	if not me then return false end
	confirm.close()
	if ok then me.yes() end
	return true
end

return confirm
