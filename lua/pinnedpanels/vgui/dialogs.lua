-- PP.Dialogs: the small popups actions open (a name to type, a key to press, a window's colours).

local PP = PinnedPanels
local T = PP.Theme

-- Small popups opened by actions. They take the keyboard only while one of their text fields has
-- focus, like windows (ppTakesKeyboard), except where typing is the whole point.

PP.Dialogs = PP.Dialogs or {}
local Dialogs = PP.Dialogs

local function paintDialog(self, w, h)
	draw.RoundedBox(6, 0, 0, w, h, T.popupBg)
	draw.RoundedBoxEx(6, 0, 0, w, 24, T.popupHeader, true, true, false, false)
	surface.SetDrawColor(T.popupBorder)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
end

local function makeDialog(title, w, h)
	local frame = vgui.Create("DFrame")
	frame:SetTitle(title)
	frame:SetSize(w, h)
	frame:Center()
	frame:SetDeleteOnClose(true)
	frame:MakePopup()
	frame.Paint = paintDialog
	frame.ppOurs = true -- never offered by the picker
	return frame
end

-- A one-line text prompt (rename, new group, custom opacity); okKey names the confirm button (default OK).
function Dialogs.Text(title, prompt, default, onOk, okKey)
	Derma_StringRequest(title, prompt, default or "", onOk, function() end, PP.L(okKey or "btn.ok"), PP.L("btn.cancel"))
end

-- Captures a key with the stock DBinder and lists conflicts before applying.
-- opts = { title, get = fn → key, set = fn(key), tag = "action:<id>" | "quick:<windowId>" }
function Dialogs.Key(opts)
	if IsValid(Dialogs.keyFrame) then Dialogs.keyFrame:Remove() end
	local frame = makeDialog(opts.title, 320, 150)
	Dialogs.keyFrame = frame

	local help = frame:Add("DLabel")
	help:Dock(TOP)
	help:DockMargin(8, 4, 8, 8)
	help:SetWrap(true)
	help:SetAutoStretchVertical(true)
	help:SetTextColor(T.textLabel)
	help:SetText(PP.L("bind.instr"))

	local binder = frame:Add("DBinder")
	binder:Dock(TOP)
	binder:DockMargin(8, 0, 8, 8)
	binder:SetTall(40)
	binder:SetValue(opts.get())
	binder.OnChange = function(_, key)
		if key == opts.get() then return end
		local function apply()
			opts.set(key)
			if IsValid(frame) then frame:Close() end
		end
		local conflicts = PP.Actions.Conflicts(key, opts.tag)
		if #conflicts == 0 then return apply() end
		Derma_Query(PP.L("conflict.query", PP.Util.KeyName(key), table.concat(conflicts, "\n- ")),
			PP.L("conflict.title"), PP.L("conflict.bind_anyway"), apply,
			PP.L("btn.cancel"), function() if IsValid(binder) then binder:SetValue(opts.get()) end end)
	end
	return frame
end

-- Per-window colours: background, header and text, each following the settings until changed.
local COLOR_ROWS = {
	{ field = "bg",     label = "color.bg",          setting = "colorBg" },
	{ field = "header", label = "color.header",      setting = "colorHeader" },
	{ field = "text",   label = "color.text_swatch", setting = "colorText" },
}

-- One colour of the dialog: its name with a Reset button, and a mixer under it. set(field, color,
-- dragging) changes the window's colour.
local function addColourRow(scroll, row, current, set)
	local bar = scroll:Add("Panel")
	bar:Dock(TOP)
	bar:SetTall(24)
	bar:DockMargin(0, 0, 0, 4)

	local label = bar:Add("DLabel")
	label:Dock(FILL)
	label:SetTextColor(T.textLabel)
	label:SetText(PP.L(row.label))

	local mixer = scroll:Add("DColorMixer")
	mixer:Dock(TOP)
	mixer:SetTall(100)
	mixer:DockMargin(0, 0, 0, 8)
	mixer:SetPalette(false)
	mixer:SetAlphaBar(true)
	mixer:SetWangs(true)
	mixer:SetColor(current or PP.Settings.Get(row.setting))
	mixer.ValueChanged = function(self, c)
		if not self.quiet then set(row.field, Color(c.r, c.g, c.b, c.a), true) end
	end

	local reset = bar:Add("PinnedPanelsButton")
	reset:Dock(RIGHT)
	reset:SetWide(60)
	reset:SetLabel(PP.L("btn.reset"))
	reset.DoClick = function()
		mixer.quiet = true -- SetColor reports a change; this one isn't the player's
		mixer:SetColor(PP.Settings.Get(row.setting))
		mixer.quiet = nil
		set(row.field, nil)
	end
end

function Dialogs.Colors(id)
	local Layout = PP.Layout
	local record = Layout.Get(id)
	if not record then return end
	if IsValid(Dialogs.colorFrame) then Dialogs.colorFrame:Remove() end
	local frame = makeDialog(PP.L("color.popup_title", Layout.Title(record)), 320, 440)
	frame:SetKeyboardInputEnabled(false)
	frame.ppTakesKeyboard = true
	Dialogs.colorFrame = frame

	local scroll = frame:Add("DScrollPanel")
	scroll:Dock(FILL)
	scroll:DockMargin(4, 4, 4, 4)

	-- The record is read again each time: an undo or a redo since the dialog opened replaced it.
	-- While a mixer is dragged, its changes continue one undo step instead of making one a frame.
	local function set(field, color, dragging)
		local current = Layout.Get(id)
		if not current then return end
		local colors = {}
		for k, v in pairs(current.colors) do colors[k] = v end
		colors[field] = color
		Layout.SetColors(id, colors, dragging)
	end

	for _, row in ipairs(COLOR_ROWS) do addColourRow(scroll, row, record.colors[row.field], set) end

	local all = scroll:Add("PinnedPanelsButton")
	all:Dock(TOP)
	all:SetTall(28)
	all:DockMargin(0, 4, 0, 0)
	all:SetLabel(PP.L("btn.reset_global"))
	all.DoClick = function()
		Layout.SetColors(id, {})
		frame:Close()
	end
	PP.Nav.EnterPopup(frame)
	return frame
end
