-- Values that several files must agree on, each defined once. A value used by one file stays a named
-- local there, next to the code it tunes; it moves here when a second file needs the same one. These
-- are the addon's own constants, not settings: the player's choices are in settings.lua.

local PP = PinnedPanels

PP.Config = {
	-- Limits and sizes that the layout, storage and the window control must agree on.
	limits = {
		MAX_TABS = 16, -- tabs in one window; more are refused when moved in, and dropped when loaded
		MAX_TITLE = 64, -- bytes in a window's or tab's name
		MAX_CONTROLS = 32, -- controls in one Quick Controls tab
		MAX_CHOICES = 32, -- choices kept for one combo box control
		MIN_W = 150, -- the smallest a window can be made, by hand or by code
		MIN_H = 100,
		DEFAULT_W = 280, -- the size of a new window
		DEFAULT_H = 400,
	},
	-- A part that covers this share of the panel it is in looks the same as that panel: the picker and the
	-- pin button offer one of the two.
	SAME_SHARE = 0.9,
	-- How many upvalues of another addon's function are looked through for the panel it builds.
	MAX_UPVALUES = 30,
	-- Notifications by how much they matter: their icon, and how many seconds they stay.
	notify = {
		done = { icon = NOTIFY_GENERIC, seconds = 6 }, -- something the player asked for happened
		hint = { icon = NOTIFY_HINT, seconds = 8 }, -- something the player should know, or can do
		error = { icon = NOTIFY_ERROR, seconds = 10 }, -- something didn't work, and why
	},
}
PP.Limits = PP.Config.limits

-- Shows a notification: level is "done", "hint" or "error" (PP.Config.notify).
function PP.Notify(level, text)
	local how = PP.Config.notify[level] or PP.Config.notify.hint
	notification.AddLegacy(text, how.icon, how.seconds)
end

-- Sources: everything pinnable is "<kind>:<name>" ("tool:weld", "adopt:3", "quick:1", "active:tool",
-- "desktop:<widget>"). Read and made through these, so a misspelt kind is a nil a linter sees.
PP.Src = {
	KINDS = {
		tool = true,
		creation = true,
		postprocess = true,
		active = true,
		quick = true,
		adopt = true,
		desktop = true
	},
}
local Src = PP.Src

function Src.Kind(src)
	return isstring(src) and src:match("^(%a+):") or nil
end

function Src.Name(src)
	return isstring(src) and src:match("^%a+:(.+)$") or nil
end

function Src.Is(src, kind)
	return Src.Kind(src) == kind
end

-- The name of src when it is of that kind, else nil: Src.NameOf("desktop:x", "desktop") is "x".
function Src.NameOf(src, kind)
	return Src.Is(src, kind) and Src.Name(src) or nil
end

function Src.Make(kind, name)
	return kind .. ":" .. name
end

-- What a window can be, besides on screen as it was placed.
PP.State = { NORMAL = "normal", MINIMIZED = "minimized", MAXIMIZED = "maximized", ROLLED = "rolled" }

-- Silkicons by what they mean here. The same icon always says the same thing, so changing what a thing
-- looks like is one line.
PP.Icons = {
	-- Kinds of pins (Theme.KIND)
	tool = "icon16/wrench.png",
	activeTool = "icon16/wrench_orange.png",
	content = "icon16/application_view_list.png",
	widget = "icon16/application_view_tile.png",
	embedded = "icon16/application_add.png",
	group = "icon16/folder.png",
	quick = "icon16/lightning.png",
	window = "icon16/application_double.png",
	-- Windows
	minimize = "icon16/application_put.png",
	restore = "icon16/application_get.png",
	up = "icon16/arrow_up.png",
	down = "icon16/arrow_down.png",
	left = "icon16/arrow_left.png",
	right = "icon16/arrow_right.png",
	roll = "icon16/arrow_in.png",
	autosize = "icon16/arrow_inout.png",
	arrange = "icon16/application_tile_horizontal.png",
	moveFront = "icon16/shape_move_front.png",
	open = "icon16/application_go.png",
	show = "icon16/eye.png",
	unpin = "icon16/cross.png",
	unpinTab = "icon16/tab_delete.png",
	lock = "icon16/lock.png",
	unlock = "icon16/lock_open.png",
	rename = "icon16/textfield_rename.png",
	colors = "icon16/color_wheel.png",
	opacity = "icon16/contrast.png",
	custom = "icon16/pencil.png",
	applyToOthers = "icon16/paintbrush.png",
	copy = "icon16/page_copy.png",
	paste = "icon16/page_paste.png",
	crop = "icon16/shape_handles.png",
	uncrop = "icon16/shape_square_delete.png",
	rebuild = "icon16/arrow_refresh.png",
	filter = "icon16/zoom.png",
	filterOff = "icon16/zoom_out.png",
	keyboard = "icon16/keyboard.png",
	contextMenu = "icon16/application_view_icons.png",
	-- Groups
	newGroup = "icon16/folder_add.png",
	moveToGroup = "icon16/folder_go.png",
	dissolve = "icon16/folder_delete.png",
	groupByCategory = "icon16/folder_wrench.png",
	members = "icon16/folder_explore.png",
	-- The addon
	cursor = "icon16/cursor.png",
	list = "icon16/application_view_list.png",
	pick = "icon16/application_form_add.png",
	undo = "icon16/arrow_rotate_anticlockwise.png",
	redo = "icon16/arrow_rotate_clockwise.png",
	reset = "icon16/arrow_undo.png",
	settings = "icon16/cog.png",
	seen = "icon16/time.png",
	layout = "icon16/application_view_columns.png",
	appearance = "icon16/palette.png",
	data = "icon16/disk.png",
	export = "icon16/page_white_get.png",
	import = "icon16/page_white_put.png",
	clear = "icon16/bin.png",
	selectAll = "icon16/table_multiple.png",
	selectNone = "icon16/shape_square.png",
	quickAdd = "icon16/lightning_add.png",
	quickRemove = "icon16/lightning_delete.png",
	wheel = "icon16/mouse.png",
	-- States
	on = "icon16/tick.png",
	off = "icon16/bullet_white.png",
}
