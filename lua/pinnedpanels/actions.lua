-- The action list: each command is declared once and feeds the window, tab and taskbar menus, the
-- palette, key settings (pinnedpanels_key_<id>) and a console command (pinnedpanels_<id> [windowId]).

local PP = PinnedPanels
PP.Actions = PP.Actions or {}
local Actions = PP.Actions
local Layout, Sources, Input, Settings, Storage, Desktop = PP.Layout, PP.Sources, PP.Input, PP.Settings, PP.Storage,
	PP.Desktop
-- PP.Dialogs and PP.CropEditor come from vgui files loaded later; they are looked up when an action runs.

Actions.list = {}
Actions.byId = {}

-- ── Declaration ─────────────────────────────────────────────
-- def = {
-- id, scope = "global" | "window" | "tab", icon,
-- label = "loc.key" | function(ctx) → text, name = "loc.key" (context-free, for Controls and conflicts)
-- menu = { group, window = order?, tab = order?, taskbar = order? },
-- palette = true?, sub = "loc.key"? (palette subtitle), bindable = true?, key = default,
-- visible(ctx)?, enabled(ctx)?, children(ctx) → { { text, icon?, run, enabled? } | { spacer = true } }?,
-- run(ctx), release(ctx)? (bindable keys only),
-- }
-- ctx = { id, window, index, tab, menu = "window" | "tab" | "taskbar" | nil }
-- icon may also be function(ctx) → path, for toggles whose icon shows their state (menus only).

local function context(id, index, menu)
	local record = id and Layout.Get(id)
	if not record then return nil end
	index = index or record.active
	return { id = record.id, window = record, index = index, tab = record.tabs[index], menu = menu }
end

function Actions.Add(def)
	Actions.byId[def.id] = def
	Actions.list[#Actions.list + 1] = def
	if def.bindable then
		def.setting = "key" .. def.id:gsub("^%l", string.upper)
		Settings.Add(def.setting, { type = "key", default = def.key or KEY_NONE, page = "controls", action = def.id })
	end
	concommand.Add("pinnedpanels_" .. def.id, function(_, _, args)
		-- An action that is held (peek) has no key to let go of when typed in the console: the command
		-- turns it on, and typed again, off.
		if def.release then
			def.heldByCommand = not def.heldByCommand
			if not def.heldByCommand then return def.release(context(args[1]) or {}) end
		end
		Actions.Run(def.id, args[1])
	end)
end

local function text(v, ctx)
	if isfunction(v) then return v(ctx) end
	return PP.L(v)
end

function Actions.Name(def)
	return PP.L(def.name or def.label)
end

local function available(def, ctx)
	if def.scope ~= "global" and not ctx then return false end
	if def.scope == "tab" and not ctx.tab then return false end
	return not def.visible or def.visible(ctx) == true
end

local function allowed(def, ctx)
	return available(def, ctx) and (not def.enabled or def.enabled(ctx) == true)
end

-- Runs an action for a window (default: the focused one) and tab index (default: its active tab).
function Actions.Run(id, windowId, index)
	local def = Actions.byId[id]
	local ctx
	if def.scope ~= "global" then
		ctx = context(windowId or Desktop.focused, index)
		if not ctx then
			print("[Pinned Panels] " .. id .. ": no window. Click one first or pass its id (pinnedpanels_list).")
			return
		end
	end
	if allowed(def, ctx) then def.run(ctx) end
end

-- ── Menus ───────────────────────────────────────────────────
-- Real DMenus built from the list, so the keyboard can drive the same menus later.

local function addChildren(menu, items)
	for _, item in ipairs(items) do
		if item.spacer then
			menu:AddSpacer()
		else
			local o = menu:AddOption(item.text, item.run)
			if item.icon then o:SetIcon(item.icon) end
			if item.enabled == false then o:SetEnabled(false) end
		end
	end
end

local function fill(menu, where, ctx)
	local defs = {}
	for _, def in ipairs(Actions.list) do
		if def.menu and def.menu[where] and available(def, ctx) then defs[#defs + 1] = def end
	end
	table.sort(defs, function(a, b) return a.menu[where] < b.menu[where] end)

	local group
	for _, def in ipairs(defs) do
		if group and def.menu.group ~= group then menu:AddSpacer() end
		group = def.menu.group
		local label = text(where == "taskbar" and def.taskbarLabel or def.label, ctx)
		local option
		if def.children then
			local sub
			sub, option = menu:AddSubMenu(label)
			addChildren(sub, def.children(ctx))
		else
			option = menu:AddOption(label, function() def.run(ctx) end)
			if def.enabled and not def.enabled(ctx) then option:SetEnabled(false) end
		end
		local icon = def.icon
		if isfunction(icon) then icon = icon(ctx) end
		if icon then option:SetIcon(icon) end
	end
end

local function open(where, ctx)
	local menu = DermaMenu()
	fill(menu, where, ctx)
	menu:Open()
	return menu
end

function Actions.OpenWindowMenu(id)
	local ctx = context(id, nil, "window")
	if ctx then return open("window", ctx) end
end

function Actions.OpenTabMenu(id, index)
	local ctx = context(id, index, "tab")
	if ctx then return open("tab", ctx) end
end

-- One action's submenu on its own, e.g. the Pinned page's "Group" button.
function Actions.OpenChildren(actionId, id)
	local def, ctx = Actions.byId[actionId], context(id, nil, "window")
	if not ctx or not available(def, ctx) then return end
	local menu = DermaMenu()
	addChildren(menu, def.children(ctx))
	menu:Open()
	return menu
end

function Actions.OpenTaskbarMenu(id)
	local ctx = context(id, nil, "taskbar")
	if ctx then return open("taskbar", ctx) end
end

-- ── Keys ────────────────────────────────────────────────────

-- Everything a key is already used for: its game bind, our actions and quick keys. F-keys also
-- get a warning that their game bind can't be blocked.
function Actions.Conflicts(key, exceptTag)
	local out = {}
	if not key or key == KEY_NONE then return out end
	local bind = input.LookupKeyBinding(key)
	if isstring(bind) and bind ~= "" then
		out[#out + 1] = PP.L("conflict.game_bind", bind)
		if key >= KEY_F1 and key <= KEY_F12 then out[#out + 1] = PP.L("conflict.fkey") end
	end
	for _, def in ipairs(Actions.list) do
		if def.setting and Settings.Get(def.setting) == key and exceptTag ~= "action:" .. def.id then
			out[#out + 1] = PP.L("conflict.bind", Actions.Name(def))
		end
	end
	for _, record in ipairs(Layout.Windows()) do
		if record.quickKey == key and exceptTag ~= "quick:" .. record.id then
			out[#out + 1] = PP.L("conflict.quick", Layout.Title(record))
		end
	end
	for _, name in ipairs(Settings.order) do
		local def = Settings.defs[name]
		if def.section == "nav" and Settings.Get(name) == key and exceptTag ~= "setting:" .. name then
			out[#out + 1] = PP.L("conflict.nav", PP.L(def.label))
		end
	end
	return out
end

-- A quick key shows or minimizes one window.
local function toggleWindow(id)
	local record = Layout.Get(id)
	if not record then return end
	if Desktop.heldBack[id] or record.state == "minimized" then
		Desktop.RestoreAndFront(id)
	else
		Layout.Minimize(id)
	end
end

local quickBound = {}

function Actions.BindKeys()
	for _, def in ipairs(Actions.list) do
		if def.setting then
			Input.SetKey("action:" .. def.id, Settings.Get(def.setting), function() Actions.Run(def.id) end,
				def.release and function() def.release() end)
		end
	end
	local bound = {}
	for _, record in ipairs(Layout.Windows()) do
		if record.quickKey then
			local id = record.id
			bound[id] = true
			Input.SetKey("quick:" .. id, record.quickKey, function() toggleWindow(id) end)
		end
	end
	for id in pairs(quickBound) do
		if not bound[id] then Input.SetKey("quick:" .. id, nil) end
	end
	quickBound = bound
end

hook.Add("PinnedPanelsSettingChanged", "PinnedPanels.Actions", function(key)
	if key:sub(1, 3) == "key" then Actions.BindKeys() end
end)

hook.Add("PinnedPanelsChanged", "PinnedPanels.Actions", function(kind)
	if kind == "windows" or kind == "style" then Actions.BindKeys() end
end)

-- ── Helpers for the declarations ────────────────────────────

local function isMulti(ctx) return #ctx.window.tabs > 1 end
local function notLocked(ctx) return not ctx.window.locked end
-- Tabs built from a function, which a rebuild runs again; content tabs and adopted panels aren't.
local REBUILDABLE = { tool = true, postprocess = true, active = true }
local function rebuildable(ctx) return REBUILDABLE[ctx.tab.src:match("^(%a+):")] == true end
local function tabTitle(ctx) return Layout.TabTitle(ctx.tab) end

local function host(ctx)
	local windowPanel = Desktop.panels[ctx.id]
	return IsValid(windowPanel) and windowPanel.hosts[ctx.tab.src] or nil
end

local function autosize(id)
	local windowPanel = Desktop.panels[id]
	if IsValid(windowPanel) then windowPanel:AutoSize() end
end

-- ── Global ──────────────────────────────────────────────────

-- F-keys can't be blocked: where the gamemode opens its own menu with F4, the cursor key starts
-- unbound. Then the first key of a short list that nothing uses is bound, once, and the player is
-- told which. If they unbind it, it stays unbound.
local function cursorKey()
	if engine.ActiveGamemode() ~= "sandbox"
		and input.LookupKeyBinding(KEY_F4) == "gm_showspare2" then return KEY_NONE end
	return KEY_F4
end

local CURSOR_KEYS = { KEY_F6, KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_HOME, KEY_INSERT, KEY_BREAK }
local CURSOR_CHOSEN = "pinnedpanels_cursor_key_chosen"

hook.Add("InitPostEntity", "PinnedPanels.Actions", function()
	if cursorKey() ~= KEY_NONE or Settings.Get("keyCursor") ~= KEY_NONE
		or cookie.GetNumber(CURSOR_CHOSEN, 0) == 1 then return end
	cookie.Set(CURSOR_CHOSEN, "1")
	for _, key in ipairs(CURSOR_KEYS) do
		if #Actions.Conflicts(key) == 0 then
			Settings.Set("keyCursor", key)
			notification.AddLegacy(PP.L("notify.cursor_bound", PP.Util.KeyName(key)), NOTIFY_HINT, 10)
			return
		end
	end
end)

Actions.Add({
	id = "cursor", scope = "global", icon = "icon16/cursor.png", label = "act.toggle_cursor",
	sub = "sub.show_cursor", palette = true, bindable = true, key = cursorKey(),
	run = function() Input.SetCursorMode(not Input.cursorMode) end,
})

Actions.Add({
	id = "palette", scope = "global", icon = "icon16/application_view_list.png", label = "card.palette",
		bindable = true,
	run = function() PP.Palette.Toggle() end,
})

Actions.Add({
	id = "peek", scope = "global", icon = "icon16/eye.png", label = "card.peek", bindable = true,
	run = function() Desktop.Peek(true) end,
	release = function() Desktop.Peek(false) end,
})

Actions.Add({
	id = "arrange", scope = "global", icon = "icon16/application_tile_horizontal.png", label = "act.auto_arrange",
	name = "kb.auto_arrange", sub = "sub.tile_visible", palette = true, bindable = true,
	-- Not the windows that aren't on screen (hidden, or waiting for their addon's window): they would
	-- take room from those that are.
	run = function()
		local how, minimized = Layout.Arrange(function(record) return Desktop.heldBack[record.id]
			or Desktop.IsDormant(record) end)
		-- Said when windows were changed to make them fit, since nothing else tells why they shrank.
		if minimized > 0 then
			notification.AddLegacy(PP.LN("arrange.minimized", minimized), NOTIFY_HINT, 8)
		elseif how == "grid" then
			notification.AddLegacy(PP.L("arrange.grid"), NOTIFY_HINT, 6)
		end
	end,
})

Actions.Add({
	id = "autosize_all", scope = "global", icon = "icon16/arrow_inout.png", label = "act.auto_size_all",
	sub = "sub.fit_content", palette = true, bindable = true,
	run = function()
		for id, windowPanel in pairs(Desktop.panels) do
			if windowPanel:IsVisible() then autosize(id) end
		end
	end,
})

Actions.Add({
	id = "reopen", scope = "global", icon = "icon16/arrow_undo.png", label = "act.reopen", name = "kb.reopen",
	sub = "sub.undo_unpin", palette = true, bindable = true,
	visible = function() return #Layout.recentlyClosed > 0 end,
	run = function()
		local id = Layout.Reopen()
		if id then Desktop.Front(id) end
	end,
})

-- Layout undo and redo: moves, resizes, unpins, merges, crops and the rest, 50 steps back.
Actions.Add({
	id = "undo", scope = "global", icon = "icon16/arrow_rotate_anticlockwise.png", label = "act.undo",
	sub = "sub.undo", palette = true, bindable = true,
	visible = function() return Layout.CanUndo() end,
	run = function() Layout.Undo() end,
})

Actions.Add({
	id = "redo", scope = "global", icon = "icon16/arrow_rotate_clockwise.png", label = "act.redo",
	sub = "sub.redo", palette = true, bindable = true,
	visible = function() return Layout.CanRedo() end,
	run = function() Layout.Redo() end,
})

Actions.Add({
	id = "restore_all", scope = "global", icon = "icon16/application_get.png", label = "act.restore_all",
	taskbarLabel = "tb.restore_all", menu = { group = "taskbar", taskbar = 2 }, sub = "sub.bring_back", palette = true,
		bindable = true,
	run = function()
		for _, record in ipairs(Layout.Windows()) do Layout.Restore(record.id) end
	end,
})

Actions.Add({
	id = "pick", scope = "global", icon = "icon16/application_form_add.png", label = "act.pick",
	sub = "sub.pick", palette = true, bindable = true,
	-- The key that opens the picker closes it too.
	run = function()
		if IsValid(PP.Picker.panel) then PP.Picker.panel:Remove() else PP.Picker.Open() end
	end,
})

Actions.Add({
	id = "unpin_all", scope = "global", icon = "icon16/cross.png", label = "act.unpin_all", sub = "sub.remove_every",
		palette = true,
	-- Asks first when there are more than a few (Batch.Unpin).
	run = function() PP.Batch.Unpin(PP.Batch.All()) end,
})

-- ── Window: tool ────────────────────────────────────────────

Actions.Add({
	id = "equip", scope = "tab", icon = "icon16/wrench.png", name = "kb.equip_tool", bindable = true,
	label = function(ctx) return PP.L("ctx.equip", tabTitle(ctx)) end,
	menu = { group = "tool", window = 10, tab = 10 },
	visible = function(ctx) return Sources.CanEquip(ctx.tab.src) end,
	run = function(ctx) Sources.Equip(ctx.tab.src) end,
})

-- ── Window: view ────────────────────────────────────────────

Actions.Add({
	id = "restore", scope = "window", icon = "icon16/arrow_up.png", label = "btn.restore",
	taskbarLabel = "tb.restore", menu = { group = "taskbar", taskbar = 1 },
	run = function(ctx) Desktop.RestoreAndFront(ctx.id) end,
})

Actions.Add({
	id = "front", scope = "window", icon = "icon16/arrow_up.png", label = "ctx.bring_front", name = "kb.bring_front",
	menu = { group = "view", window = 20 }, bindable = true,
	run = function(ctx) Desktop.RestoreAndFront(ctx.id) end,
})

Actions.Add({
	id = "minimize", scope = "window", icon = "icon16/application_put.png", label = "ctx.minimize",
		name = "kb.minimize",
	menu = { group = "view", window = 21 }, bindable = true,
	run = function(ctx) Layout.Minimize(ctx.id) end,
})

Actions.Add({
	id = "maximize", scope = "window", icon = "icon16/application_double.png", label = "kb.maximize", bindable = true,
	enabled = notLocked,
	run = function(ctx) Layout.ToggleMaximize(ctx.id) end,
})

-- Rolled up to its header; double-clicking the header does the same.
Actions.Add({
	id = "roll", scope = "window", icon = "icon16/arrow_in.png", name = "kb.roll", bindable = true,
	label = function(ctx) return PP.L(ctx.window.state == "rolled" and "ctx.unroll" or "ctx.roll") end,
	menu = { group = "view", window = 22 },
	enabled = function(ctx) return ctx.window.state == "normal" or ctx.window.state == "rolled" end,
	run = function(ctx) Layout.ToggleRoll(ctx.id) end,
})

-- Only while the C menu is open, like GMod's own tool panel there.
Actions.Add({
	id = "context_menu", scope = "window", name = "ctx.with_context",
	icon = function(ctx) return ctx.window.showWith and "icon16/tick.png" or "icon16/application_view_icons.png" end,
	label = "ctx.with_context", menu = { group = "view", window = 24 },
	run = function(ctx) Layout.SetShowWith(ctx.id, not ctx.window.showWith and "contextmenu" or nil) end,
})

-- ── Window: size and content ────────────────────────────────

Actions.Add({
	id = "autosize", scope = "window", icon = "icon16/arrow_inout.png", label = "ctx.autosize", name = "kb.autosize",
	menu = { group = "size", window = 30 }, bindable = true,
	run = function(ctx) autosize(ctx.id) end,
})

Actions.Add({
	id = "crop", scope = "tab", icon = "icon16/shape_handles.png",
	label = function(ctx) return PP.L(ctx.tab.crop and "ctx.edit_crop" or "ctx.crop_panel") end,
	name = "ctx.crop_panel", menu = { group = "size", window = 31, tab = 31 },
	run = function(ctx) PP.CropEditor.Open(ctx.id, ctx.index) end,
})

Actions.Add({
	id = "uncrop", scope = "tab", icon = "icon16/shape_square_delete.png", label = "ctx.remove_crop",
	menu = { group = "size", window = 32, tab = 32 },
	visible = function(ctx) return ctx.tab.crop ~= nil end,
	run = function(ctx)
		local c, record = ctx.tab.crop, ctx.window
		Layout.SetCrop(ctx.id, ctx.index, nil)
		if ctx.index == record.active and record.state ~= "maximized" then
			Layout.SetGeometry(ctx.id, record.x, record.y, record.w + c.l + c.r, record.h + c.t + c.b, true)
		end
	end,
})

Actions.Add({
	id = "rebuild", scope = "tab", icon = "icon16/arrow_refresh.png", label = "ctx.rebuild",
	menu = { group = "size", window = 33, tab = 33 },
	visible = function(ctx) return rebuildable(ctx) and host(ctx) ~= nil end,
	run = function(ctx) host(ctx):MarkForRebuild() end,
})

-- ── Window: style ───────────────────────────────────────────

Actions.Add({
	id = "colors", scope = "window", icon = "icon16/color_wheel.png", label = "ctx.change_colors",
	menu = { group = "style", window = 40 },
	run = function(ctx) PP.Dialogs.Colors(ctx.id) end,
})

Actions.Add({
	id = "rename", scope = "window", icon = "icon16/textfield_rename.png", label = "ctx.rename",
	menu = { group = "style", window = 41 },
	run = function(ctx)
		local record = ctx.window
		PP.Dialogs.Text(PP.L("rename.title"), PP.L("rename.desc"), Layout.Title(record), function(title)
			Layout.Rename(ctx.id, nil, title)
		end)
	end,
})

Actions.Add({
	id = "rename_tab", scope = "tab", icon = "icon16/textfield_rename.png", label = "ctx.rename",
	menu = { group = "style", tab = 41 },
	run = function(ctx)
		PP.Dialogs.Text(PP.L("rename.title"), PP.L("rename.desc"), tabTitle(ctx), function(title)
			Layout.Rename(ctx.id, ctx.index, title)
		end)
	end,
})

Actions.Add({
	id = "quick_key", scope = "window", icon = "icon16/lightning.png", name = "ctx.assign_quick",
	label = function(ctx)
		local key = ctx.window.quickKey
		if not key then return PP.L("ctx.assign_quick") end
		return PP.L("ctx.quick_key", PP.Util.KeyName(key))
	end,
	menu = { group = "style", window = 42 },
	run = function(ctx)
		PP.Dialogs.Key({
			title = PP.L("quick.key_title", Layout.Title(ctx.window)),
			get = function() return (Layout.Get(ctx.id) or {}).quickKey or KEY_NONE end,
			set = function(key) Layout.SetQuickKey(ctx.id, key) end,
			tag = "quick:" .. ctx.id,
		})
	end,
})

Actions.Add({
	id = "filter", scope = "window", name = "ctx.show_filter",
	icon = function(ctx) return ctx.window.filterBar and "icon16/zoom_out.png" or "icon16/zoom.png" end,
	label = function(ctx) return PP.L(ctx.window.filterBar and "ctx.hide_filter" or "ctx.show_filter") end,
	menu = { group = "style", window = 43 },
	run = function(ctx) Layout.SetFilterBar(ctx.id, not ctx.window.filterBar) end,
})

-- Another addon's panel that isn't a text field (an editor, say) can take the keyboard when clicked.
Actions.Add({
	id = "needs_keyboard", scope = "tab", name = "ctx.needs_keyboard", label = "ctx.needs_keyboard",
	icon = function(ctx) return ctx.tab.adopt.needsKeyboard and "icon16/tick.png" or "icon16/keyboard.png" end,
	menu = { group = "style", window = 45, tab = 45 },
	visible = function(ctx) return ctx.tab.adopt ~= nil end,
	run = function(ctx) Layout.SetAdopt(ctx.id, ctx.index, { needsKeyboard = not ctx.tab.adopt.needsKeyboard }) end,
})

-- A pin that comes back with a command the player allowed has it run at join, unless this is
-- turned off: it is the one opener that runs without a click.
Actions.Add({
	id = "auto_open", scope = "tab", name = "ctx.auto_open", label = "ctx.auto_open",
	icon = function(ctx) return PP.Recipes.AutoOpens(ctx.tab.adopt) and "icon16/tick.png"
		or "icon16/application_go.png" end,
	menu = { group = "style", window = 46, tab = 46 },
	visible = function(ctx)
		local a = ctx.tab.adopt
		return a ~= nil and a.recipe.kind == "command" and a.recipe.confirmed == true
	end,
	run = function(ctx) Layout.SetAdopt(ctx.id, ctx.index,
		{ autoOpen = not PP.Recipes.AutoOpens(ctx.tab.adopt), autoFails = 0 }) end,
})

-- ── Window: groups ────────────────────────────────────

local function moveAllOrSayFull(fromId, toId)
	if Layout.MoveAllTabs(fromId, toId) then return end
	notification.AddLegacy(PP.L("group.full", PP.Limits.MAX_TABS), NOTIFY_ERROR, 6)
end

Actions.Add({
	id = "group", scope = "window", icon = "icon16/folder.png", label = "ctx.group",
	menu = { group = "group", window = 50 },
	visible = function(ctx) return not isMulti(ctx) end,
	children = function(ctx)
		local items = {}
		for _, record in ipairs(Layout.Windows()) do
			if record.id ~= ctx.id and (record.title or #record.tabs > 1) then
				local id = record.id
				items[#items + 1] = { text = PP.LN("group.row", #record.tabs, Layout.Title(record)),
					icon = "icon16/folder_go.png",
					run = function() moveAllOrSayFull(ctx.id, id) end }
			end
		end
		if #items > 0 then items[#items + 1] = { spacer = true } end
		items[#items + 1] = { text = PP.L("ctx.new_group"), icon = "icon16/folder_add.png", run = function()
			PP.Dialogs.Text(PP.L("new.group_title"), PP.L("new.group_desc"), "", function(name)
				local g = Layout.NewGroup(name)
				if g then moveAllOrSayFull(ctx.id, g) end
			end, "btn.create")
		end }
		return items
	end,
})

Actions.Add({
	id = "move_out", scope = "tab", icon = "icon16/folder_go.png",
	label = function(ctx)
		if ctx.menu == "tab" then return PP.L("tab.move_out") end
		return PP.L("ctx.ungroup_named", tabTitle(ctx))
	end,
	name = "tab.move_out", menu = { group = "group", window = 51, tab = 51 },
	visible = isMulti,
	run = function(ctx)
		local id = Layout.MoveTab(ctx.id, ctx.index, nil)
		if id then Desktop.Front(id) end
	end,
})

Actions.Add({
	id = "move_left", scope = "tab", icon = "icon16/arrow_left.png", label = "tab.move_left",
	menu = { group = "group", tab = 52 },
	visible = function(ctx) return ctx.index > 1 end,
	run = function(ctx) Layout.MoveTab(ctx.id, ctx.index, ctx.id, ctx.index - 1) end,
})

Actions.Add({
	id = "move_right", scope = "tab", icon = "icon16/arrow_right.png", label = "tab.move_right",
	menu = { group = "group", tab = 53 },
	visible = function(ctx) return ctx.index < #ctx.window.tabs end,
	run = function(ctx) Layout.MoveTab(ctx.id, ctx.index, ctx.id, ctx.index + 1) end,
})

Actions.Add({
	id = "unpin_tab", scope = "tab", icon = "icon16/tab_delete.png",
	label = function(ctx)
		if ctx.menu == "tab" then return PP.L("ctx.unpin") end
		return PP.L("ctx.unpin_named", tabTitle(ctx))
	end,
	name = "ctx.unpin_active", menu = { group = "group", window = 54, tab = 90 },
	visible = isMulti,
	run = function(ctx) Layout.UnpinTab(ctx.id, ctx.index) end,
})

Actions.Add({
	id = "unpin_group_tabs", scope = "window", icon = "icon16/cross.png", label = "ctx.unpin_all_group",
	menu = { group = "group", window = 55 },
	visible = isMulti,
	run = function(ctx) Layout.ClearTabs(ctx.id) end,
})

Actions.Add({
	id = "dissolve", scope = "window", icon = "icon16/folder_delete.png", label = "ctx.dissolve",
	menu = { group = "group", window = 56 },
	visible = isMulti,
	run = function(ctx) Layout.Dissolve(ctx.id) end,
})

-- ── Window: opacity, position ───────────────────────────────

local OPACITY_STEPS = { 100, 75, 50, 25, 0 } -- per cent, in the window's menu and the menu for several

Actions.Add({
	id = "opacity", scope = "window", icon = "icon16/contrast.png", label = "ctx.idle_opacity",
	menu = { group = "opacity", window = 60 },
	children = function(ctx)
		local current = ctx.window.opacity
		local function tick(on) return on and "icon16/tick.png" or nil end
		local items = {
			{ text = PP.L("ctx.use_global", Settings.Get("idleOpacity")), icon = tick(current == nil),
				run = function() Layout.SetOpacity(ctx.id, nil) end },
		}
		for _, pct in ipairs(OPACITY_STEPS) do
			items[#items + 1] = { text = pct .. "%", icon = tick(current == pct / 100),
				run = function() Layout.SetOpacity(ctx.id, pct / 100) end }
		end
		items[#items + 1] = { spacer = true }
		items[#items + 1] = { text = PP.L("ctx.custom"), icon = "icon16/pencil.png", run = function()
			local pct = math.Round((current or Settings.Get("idleOpacity") / 100) * 100)
			PP.Dialogs.Text(PP.L("custom.idle_title"), PP.L("custom.idle_desc"), tostring(pct), function(value)
				local n = tonumber(value)
				if n then Layout.SetOpacity(ctx.id, math.Clamp(n, 0, 100) / 100) end
			end, "btn.apply")
		end }
		return items
	end,
})

Actions.Add({
	id = "lock", scope = "window", name = "ctx.lock",
	icon = function(ctx) return ctx.window.locked and "icon16/lock_open.png" or "icon16/lock.png" end,
	label = function(ctx) return PP.L(ctx.window.locked and "ctx.unlock" or "ctx.lock") end,
	menu = { group = "position", window = 70 },
	run = function(ctx) Layout.SetLocked(ctx.id, not ctx.window.locked) end,
})

-- The geometry clipboard lives for the session.
Actions.Add({
	id = "copy_geometry", scope = "window", icon = "icon16/page_copy.png", label = "ctx.copy_pos",
	menu = { group = "position", window = 71 },
	run = function(ctx)
		local r = ctx.window
		Actions.clipboard = { x = r.x, y = r.y, w = r.w, h = r.h }
	end,
})

Actions.Add({
	id = "paste_geometry", scope = "window", icon = "icon16/page_paste.png", label = "ctx.paste_pos",
	menu = { group = "position", window = 72 },
	enabled = function(ctx) return Actions.clipboard ~= nil and notLocked(ctx) end,
	run = function(ctx)
		local c = Actions.clipboard
		Layout.SetGeometry(ctx.id, c.x, c.y, c.w, c.h)
	end,
})

Actions.Add({
	id = "unpin", scope = "window", icon = "icon16/cross.png", label = "ctx.unpin", name = "kb.unpin",
	taskbarLabel = "tb.unpin", menu = { group = "unpin", window = 90, taskbar = 3 }, bindable = true,
	run = function(ctx) Layout.Unpin(ctx.id) end,
})

-- ── Several windows at once ─────────────────────────────────
-- What can be done to a list of windows is PP.Batch (batch.lua); these are its menu and actions.

local Batch = PP.Batch

-- The menu for a list of windows: the Pinned page's "Actions" button and a right-click on a selected
-- taskbar entry.
function Actions.OpenBatchMenu(ids)
	if #ids == 0 then return end
	local menu = DermaMenu()
	local function add(key, icon, fn)
		menu:AddOption(PP.L(key, #ids), fn):SetIcon(icon)
	end
	add("batch.restore", "icon16/application_get.png", function() Batch.Restore(ids) end)
	add("batch.minimize", "icon16/application_put.png", function() Batch.Minimize(ids) end)
	menu:AddSpacer()
	add("batch.group", "icon16/folder_add.png", function()
		PP.Dialogs.Text(PP.L("new.group_title"), PP.L("new.group_desc"), "", function(name) Batch.Group(ids, name) end,
			"btn.create")
	end)
	add("batch.group_category", "icon16/folder_wrench.png", function() Batch.GroupByCategory(ids) end)
	menu:AddSpacer()
	add("batch.lock", "icon16/lock.png", function() Batch.Lock(ids, true) end)
	add("batch.unlock", "icon16/lock_open.png", function() Batch.Lock(ids, false) end)
	local sub, option = menu:AddSubMenu(PP.L("ctx.idle_opacity"))
	option:SetIcon("icon16/contrast.png")
	sub:AddOption(PP.L("ctx.use_global", Settings.Get("idleOpacity")), function() Batch.Opacity(ids, nil) end)
	for _, pct in ipairs(OPACITY_STEPS) do
		sub:AddOption(pct .. "%", function() Batch.Opacity(ids, pct / 100) end)
	end
	menu:AddSpacer()
	add("batch.unpin", "icon16/cross.png", function() Batch.Unpin(ids) end)
	menu:AddSpacer()
	menu:AddOption(PP.L("batch.clear"), Batch.Clear):SetIcon("icon16/shape_square.png")
	menu:Open()
	return menu
end

Actions.Add({
	id = "minimize_all", scope = "global", icon = "icon16/application_put.png", label = "act.minimize_all",
	sub = "sub.minimize_all", palette = true, bindable = true,
	run = function() Batch.Minimize(Batch.All()) end,
})

Actions.Add({
	id = "group_by_category", scope = "global", icon = "icon16/folder_wrench.png", label = "act.group_category",
	sub = "sub.group_category", palette = true,
	run = function()
		local merged, groups = Batch.GroupByCategory(Batch.All())
		notification.AddLegacy(merged > 0 and PP.L("batch.grouped", merged, groups) or PP.L("batch.grouped_none"),
			NOTIFY_GENERIC, 6)
	end,
})

-- This window's look or size, given to every other window or to the selected ones.
Actions.Add({
	id = "apply_to_others", scope = "window", icon = "icon16/paintbrush.png", label = "ctx.apply_to_others",
	menu = { group = "opacity", window = 62 },
	children = function(ctx)
		local selected = Batch.Ids()
		local items = {
			{ text = PP.L("apply.look_all"), icon = "icon16/color_wheel.png",
				run = function() Batch.CopyLook(ctx.id, Batch.All()) end },
			{ text = PP.L("apply.size_all"), icon = "icon16/arrow_inout.png",
				run = function() Batch.CopySize(ctx.id, Batch.All()) end },
		}
		if #selected > 0 then
			items[#items + 1] = { spacer = true }
			items[#items + 1] = { text = PP.L("apply.look_selected", #selected), icon = "icon16/color_wheel.png",
				run = function() Batch.CopyLook(ctx.id, selected) end }
			items[#items + 1] = { text = PP.L("apply.size_selected", #selected), icon = "icon16/arrow_inout.png",
				run = function() Batch.CopySize(ctx.id, selected) end }
		end
		return items
	end,
})

Actions.BindKeys()
