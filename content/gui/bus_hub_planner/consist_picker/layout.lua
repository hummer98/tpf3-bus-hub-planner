-- The consist picker: the window's sizes (UI px) and the widths worked out of
-- its texts. Pure Lua; the stylesheet (consist_picker.css.lua) reads it too.
-- Every class of the window starts with PRE: two mods with the picker in them
-- must not share one.
local layout = {}

layout.PRE = "bhp-pick-"
-- the window's content, and its two columns on each screen
layout.WIDTH = 1044
layout.GAP = 8
layout.TIGHT = 4
layout.LEFT = { pick = 724, edit = 640 }
function layout.right(screen) return layout.WIDTH - layout.GAP - layout.LEFT[screen] end
-- a row: its padding left and right, and the room the list's scroll bar takes
-- (8 wide, 4 before it), kept whether it is shown or not, so that the columns
-- stand under their heads
layout.PAD = 6
layout.BAR = 12
layout.ROW_H = 34
layout.HEAD_H = 22
-- a list as high as this scrolls
layout.LIST_H = 7 * 34
-- the cars' pictures: as high as PIC_H. PIC_M: a picture's width for a metre
-- of the car (the pictures drawn are base's icon20: 6.65 px for a metre, 40
-- high; its larger ones, 16 for 96, have about the same ratio)
layout.PIC_H = 22
layout.PIC_M = 16 / 96
layout.PIC_GAP = 2
layout.PIC_MAX = { left = 100, right = 68 }
layout.STRIP = { pick = 148, edit = 88 }
layout.SMALL = 24
layout.ICON = 18
layout.SORT_ICON = 14
layout.GRIP = 16
-- the number between "-" and "+"
layout.COUNT = 22
-- the columns: their least widths
layout.COLS = { "capacity", "topSpeed", "length", "price" }
layout.COL_MIN = { pick = { 40, 52, 60, 100 }, edit = { 40, 52, 52, 100 } }
-- a width has a class of its own, by STEP
layout.STEP = 4

function layout.up(w) return math.ceil(w / layout.STEP) * layout.STEP end
function layout.down(w) return math.floor(w / layout.STEP) * layout.STEP end
function layout.w(w) return layout.PRE .. "w" .. string.format("%d", layout.up(w)) end

function layout.rowWidth(screen) return layout.LEFT[screen] - 2 * layout.PAD - layout.BAR end

-- A list's columns: cells = { { text a column } a row }, width(text) at the
-- font drawn. Returns the widths and the room left for the names.
function layout.columns(screen, cells, width)
	local out = {}
	for c in ipairs(layout.COLS) do
		out[c] = math.max(layout.COL_MIN[screen][c], layout.SORT_ICON + layout.TIGHT + layout.ICON)
		for _, row in ipairs(cells) do out[c] = math.max(out[c], width(row[c])) end
		out[c] = layout.up(out[c])
	end
	local room = layout.rowWidth(screen) - layout.STRIP[screen] - layout.GAP
	for _, w in ipairs(out) do room = room - w - layout.GAP end
	if screen == "edit" then room = room - layout.SMALL - layout.GAP end
	return out, layout.down(room)
end

-- The room for a car's name on the right: after its picture and before its
-- number, or the editor's grip, buttons and number.
function layout.carRoom(screen, count)
	local w = layout.right(screen) - 2 * layout.PAD - layout.BAR - layout.PIC_MAX.right - layout.GAP
	if screen == "edit" then
		w = w - layout.GRIP - layout.GAP - 3 * (layout.SMALL + layout.GAP) - math.max(layout.COUNT, count) - layout.GAP
	else
		w = w - count - layout.GAP
	end
	return layout.down(w)
end

-- The room for a sum's word beside its value (px wide) on the right, after its
-- icon: the row's padding and the gaps between its parts taken off.
layout.SUM_PAD = 10
layout.SUM_GAP = 8
function layout.sumRoom(screen, value)
	return layout.right(screen) - 2 * layout.SUM_PAD - layout.ICON - 3 * layout.SUM_GAP - value
end

-- A picture's size for a car of a length, no wider than max; high: its height.
function layout.picture(length, high, max)
	local w = type(length) == "number" and math.floor(length * layout.PIC_M * high + 0.5) or max
	return math.max(8, math.min(w, max))
end

return layout
