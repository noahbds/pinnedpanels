-- PinnedPanelsWindow: a popup showing one window record. It draws its header and buttons and
-- hit-tests drag, 8-way resize and the buttons itself, with no overlay panels. It only reports
-- gestures to Layout; the desktop applies records back to it.

local PP = PinnedPanels
local Layout, Geom, Input, Settings, Sources, Theme = PP.Layout, PP.Geom, PP.Input, PP.Settings, PP.Sources, PP.Theme

-- Design pixels, drawn through S.
local S = Theme.S
local HEADER, EDGE, GAP = Theme.WINDOW_HEADER, Theme.WINDOW_EDGE, Theme.WINDOW_GAP
local CORNER = 16
local BTN_W, BTN_H, BTN_Y = 26, 18, 3
local MIN_W, MIN_H = PP.Limits.MIN_W, PP.Limits.MIN_H
local MIN_CROPPED = 60
local AUTOSIZE_ANIM = 0.12
local AUTOSIZE_MAX_W, AUTOSIZE_MAX_H = 0.6, 0.92
local AUTOSIZE_DEADBAND = 12
local FIT_LOOK = 0.25                  -- seconds between two looks at the content's height, for a window kept fitted
local DOUBLE_CLICK = 0.35
local EDGE_ZONE = 8                    -- design pixels from the screen's edge where a dragged window is tiled
local FADE_TIME = 0.1                  -- seconds a change of opacity takes (setting animations)
local WHEEL_STEP, WHEEL_MIN = 0.1, 0.1 -- idle opacity per wheel notch over the header, and the least
local WHEEL_NOTE_TIME = 1.2            -- seconds the new opacity is shown on the header

-- Slot 1 is the rightmost button.
local BUTTONS = { "close", "max", "min" }
local BUTTON_SLOT = { close = 1, max = 2, min = 3 }

local ZONES = {
	n = { n = true },
	s = { s = true },
	e = { e = true },
	w = { w = true },
	ne = { n = true, e = true },
	nw = { n = true, w = true },
	se = { s = true, e = true },
	sw = { s = true, w = true },
}
local CURSORS = {
	n = "sizens",
	s = "sizens",
	e = "sizewe",
	w = "sizewe",
	ne = "sizenesw",
	sw = "sizenesw",
	nw = "sizenwse",
	se = "sizenwse",
	header = "sizeall",
}

local headerTint = Color(0, 0, 0)

local PANEL = {}

function PANEL:Init()
	self:ApplyScale()
	hook.Add("PinnedPanelsScaleChanged", self, function()
		self:ApplyScale()
		self:ApplyRecord()
	end)
	self.hosts = {}
	self.titleText = ""
	self.ppTakesKeyboard = true
	self.strip = self:Add("PinnedPanelsTabStrip")
	self.strip:Dock(TOP)
	self.strip:SetVisible(false)
end

function PANEL:ApplyScale()
	self:DockPadding(S(EDGE), S(HEADER) + S(GAP), S(EDGE), S(EDGE))
end

function PANEL:SetWindowId(id)
	self.id = id
	self:ApplyRecord()
end

-- The tab shown: the active one, or the first available one while the active one is dormant.
-- Returns the tab and its index in the record.
function PANEL:ShownTab()
	local record = self.rec
	local tab = record.tabs[record.active]
	if tab and Sources.Get(tab.src) then return tab, record.active end
	for i, t in ipairs(record.tabs) do
		if Sources.Get(t.src) then return t, i end
	end
end

function PANEL:ShownHost()
	local tab = self:ShownTab()
	return tab and self.hosts[tab.src]
end

-- The crop in effect: none while maximized or while the crop editor is open.
function PANEL:ActiveCrop(tab)
	if not tab or self.rec.state == PP.State.MAXIMIZED or self.editing then return nil end
	return tab.crop
end

-- Re-reads the record: geometry (unless a gesture or animation is in progress), title, tabs and crop.
function PANEL:ApplyRecord()
	local record = Layout.Get(self.id)
	if not record then return end
	self.rec = record
	-- Rolled up, the window is its header; the record keeps the height it unrolls to.
	local rolled = record.state == PP.State.ROLLED
	if not (self.drag or self.resize or self.animating or self.editing) then
		self:SetPos(record.x, record.y)
		self:SetSize(record.w, rolled and S(HEADER) or record.h)
	end

	local tab, shown = self:ShownTab()
	local crop = self:ActiveCrop(tab)
	local title = record.title or (tab and Layout.TabTitle(tab)) or ""
	-- Not for a pinned window's own title strip, which is always cropped away: only for a crop the
	-- player made.
	local strip = crop and tab and tab.adopt and crop.l == 0 and crop.r == 0 and crop.b == 0
	if crop and not strip then title = PP.L("ind.cropped", title) end
	self.titleText = title

	local items = {}
	for i, t in ipairs(record.tabs) do
		if Sources.Get(t.src) then items[#items + 1] = { index = i, title = Layout.TabTitle(t) } end
	end
	self.strip:SetVisible(#items > 1 and not rolled)
	self.strip:Setup(record, items, shown)

	local keep = {}
	for _, it in ipairs(items) do keep[record.tabs[it.index].src] = true end
	for src, host in pairs(self.hosts) do
		if not keep[src] then
			host:Unbuild()
			host:Remove()
			self.hosts[src] = nil
		end
	end
	if tab and not self.hosts[tab.src] then
		local host = self:Add("PinnedPanelsTabHost")
		host:Dock(FILL)
		host:SetSource(tab.src)
		self.hosts[tab.src] = host
	end
	for src, host in pairs(self.hosts) do
		host:SetVisible(not rolled and tab ~= nil and src == tab.src)
		host:SetFilterBar(record.filterBar)
	end
	if tab then self.hosts[tab.src]:SetCrop(crop) end
	self:InvalidateLayout()
end

-- Before the window is removed: every tab hands its content back (embedded panels aren't ours).
function PANEL:Unbuild()
	for _, host in pairs(self.hosts) do host:Unbuild() end
end

-- A language change: the tab hosts' text and content, then the title.
function PANEL:Relocalize()
	for _, host in pairs(self.hosts) do host:Relocalize() end
	self:ApplyRecord()
end

-- An embedded window that says how small it can go (a DFrame's SetMinWidth) is never made smaller, with
-- our chrome around it.
function PANEL:MinSize()
	local tab = self:ShownTab()
	if self:ActiveCrop(tab) then return MIN_CROPPED, MIN_CROPPED end
	local w, h, box = PP.Embed.MinSize(tab and tab.src)
	if w and IsValid(box) and box:IsVisible() then
		return math.max(MIN_W, w + self:GetWide() - box:GetWide()), math.max(MIN_H, h + self:GetTall() - box:GetTall())
	end
	return MIN_W, MIN_H
end

-- ── Hit-testing ─────────────────────────────────────────────

-- Returns "close"/"max"/"min", a resize zone ("n", "se", …), "header" or nil (the body). A rolled-up
-- window is all header: it moves but doesn't resize.
function PANEL:Zone(x, y)
	local w, h = self:GetSize()
	if x < 0 or y < 0 or x >= w or y >= h then return nil end
	local btnY = S(BTN_Y)
	if y >= btnY and y < btnY + S(BTN_H) then
		local slot = math.floor((w - 2 - x) / S(BTN_W)) + 1
		if x < w - 2 and BUTTONS[slot] then return BUTTONS[slot] end
	end
	if self.rec and self.rec.state == PP.State.ROLLED then return "header" end
	local edge, corner = S(EDGE), S(CORNER)
	local n, s, west, e = y < edge, y >= h - edge, x < edge, x >= w - edge
	if n or s or west or e then
		if n or s then
			west, e = west or x < corner, e or x >= w - corner
		else
			n, s = y < corner, y >= h - corner
		end
		return (n and "n" or s and "s" or "") .. (west and "w" or e and "e" or "")
	end
	if y < S(HEADER) then return "header" end
end

-- ── Gestures ────────────────────────────────────────────────

local snapping = PP.Util.Snapping

function PANEL:OnCursorMoved(x, y)
	if self.drag then return self:DragTo() end
	if self.resize then return self:ResizeTo() end
	local zone = self:Zone(x, y)
	if zone == self.hover then return end
	self.hover = zone
	local locked = self.rec and self.rec.locked
	self:SetCursor(not locked and CURSORS[zone] or "arrow")
end

function PANEL:OnCursorExited()
	if not (self.drag or self.resize) then self.hover = nil end
end

function PANEL:OnMousePressed(code)
	self:MoveToFront()
	PP.Desktop.SetFocused(self.id)
	local record = self.rec
	local zone = self:Zone(self:CursorPos())
	if code == MOUSE_RIGHT then
		if zone then PP.Actions.OpenWindowMenu(self.id) end
		return
	end
	if code ~= MOUSE_LEFT then return end
	if BUTTON_SLOT[zone] then
		self.pressed = zone
		self:MouseCapture(true)
		return
	end
	-- Double-clicking the header rolls the window up to it, or back down.
	if zone == "header" then
		local now = RealTime()
		if self.lastHeaderClick and now - self.lastHeaderClick < DOUBLE_CLICK then
			self.lastHeaderClick = nil
			Layout.ToggleRoll(self.id)
			return
		end
		self.lastHeaderClick = now
	end
	if not zone or record.locked then return end

	local mx, my = input.GetCursorPos()
	local x, y = self:GetPos()
	local w, h = self:GetSize()
	if zone == "header" then
		-- Dragging a maximized window restores it under the cursor, keeping the grab point in proportion.
		if record.state == PP.State.MAXIMIZED then
			local fx = (mx - x) / w
			Layout.ToggleMaximize(self.id)
			self:ApplyRecord()
			w, h = record.w, record.h
			x = math.Round(mx - fx * w)
			self:SetPos(x, y)
		end
		self.drag = { dx = mx - x, dy = my - y, startX = x, startY = y }
	else
		local tab, index = self:ShownTab()
		local crop = self:ActiveCrop(tab)
		self.resize = {
			zone = ZONES[zone],
			mx = mx,
			my = my,
			x = x,
			y = y,
			w = w,
			h = h,
			index = index,
			crop = crop and { l = crop.l, t = crop.t, r = crop.r, b = crop.b }
		}
	end
	self.others = PP.Desktop.SnapRects(self.id)
	self:MouseCapture(true)
end

-- Shift keeps the move on one axis, the one it has gone furthest along. At an edge of the screen the
-- window would be tiled there when let go (Geom.EdgeZone), which is shown, not done yet.
function PANEL:DragTo()
	local drag = self.drag
	local mx, my = input.GetCursorPos()
	local w, h = self:GetSize()
	local ux, uy, uw, uh = Geom.Usable()
	local x, y = mx - drag.dx, my - drag.dy
	local shift = Input.ShiftHeld()
	if shift then x, y = Geom.KeepAxis(x, y, drag.startX, drag.startY) end
	local snap = snapping()
	if snap then x, y = Geom.SnapMove(x, y, w, h, self.others, Settings.Get("snapDistance"), ux, uy, uw, uh) end
	x, y = Geom.Fit(x, y, w, h, ux, uy, uw, uh)
	self:SetPos(x, y)
	drag.zone = Settings.Get("edgeTiling") and not shift and not self.rec.locked
		and Geom.EdgeZone(mx, my, S(EDGE_ZONE), ux, uy, uw, uh) or nil
	PP.WindowGuides = { zone = drag.zone }
	if snap and not drag.zone then
		PP.WindowGuides.xs, PP.WindowGuides.ys = Geom.GuideLines({ x = x, y = y, w = w, h = h }, self.others, ux, uy,
			uw, uh)
	end
end

-- Moves only the dragged edges; each snaps to lines on its own axis (a size-0 rect). On a cropped tab
-- the dragged edge trims or reveals content instead, up to the uncropped edge.
function PANEL:ResizeTo()
	local r, z = self.resize, self.resize.zone
	local mx, my = input.GetCursorPos()
	local ux, uy, uw, uh = Geom.Usable()
	local snap, dist = snapping(), Settings.Get("snapDistance")
	local minW, minH = self:MinSize()
	local crop = r.crop
	local x, y, w, h = r.x, r.y, r.w, r.h
	local right, bottom = r.x + r.w, r.y + r.h

	if z.e then
		local edge = math.min(right + mx - r.mx, ux + uw)
		if snap then edge = Geom.SnapAxis(edge, 0, ux, uw, self.others, "x", dist) end
		w = math.max(minW, edge - x)
		if crop then w = math.min(w, r.w + crop.r) end
	elseif z.w then
		local edge = math.max(r.x + mx - r.mx, ux)
		if snap then edge = Geom.SnapAxis(edge, 0, ux, uw, self.others, "x", dist) end
		w = math.max(minW, right - edge)
		if crop then w = math.min(w, r.w + crop.l) end
		x = right - w
	end
	if z.s then
		local edge = math.min(bottom + my - r.my, uy + uh)
		if snap then edge = Geom.SnapAxis(edge, 0, uy, uh, self.others, "y", dist) end
		h = math.max(minH, edge - y)
		if crop then h = math.min(h, r.h + crop.b) end
	elseif z.n then
		local edge = math.max(r.y + my - r.my, uy)
		if snap then edge = Geom.SnapAxis(edge, 0, uy, uh, self.others, "y", dist) end
		h = math.max(minH, bottom - edge)
		if crop then h = math.min(h, r.h + crop.t) end
		y = bottom - h
	end
	-- Shift on a corner keeps the window's shape.
	if Input.ShiftHeld() and not crop then x, y, w, h = Geom.KeepShape(z, x, y, w, h, r, minW, minH, uw, uh) end
	self:SetPos(x, y)
	self:SetSize(w, h)

	if crop then
		local dw, dh = w - r.w, h - r.h
		r.newCrop = {
			l = z.w and crop.l - dw or crop.l,
			r = z.e and crop.r - dw or crop.r,
			t = z.n and crop.t - dh or crop.t,
			b = z.s and crop.b - dh or crop.b,
		}
		self:ShownHost():SetCrop(r.newCrop)
	end
	PP.WindowGuides = nil
	if snap then
		PP.WindowGuides = {}
		PP.WindowGuides.xs, PP.WindowGuides.ys = Geom.GuideLines({ x = x, y = y, w = w, h = h }, self.others, ux, uy,
			uw, uh)
	end
end

function PANEL:OnMouseReleased(code)
	if code ~= MOUSE_LEFT then return end
	self:MouseCapture(false)
	if self.pressed then
		local button = self.pressed
		self.pressed = nil
		if self:Zone(self:CursorPos()) ~= button then return end
		if button == "close" then
			Layout.Unpin(self.id)
		elseif button == "max" then
			Layout.ToggleMaximize(self.id)
		else
			Layout.Minimize(self.id)
		end
		return
	end
	if self.drag or self.resize then
		local resize, zone = self.resize, self.drag and self.drag.zone
		self.drag, self.resize, self.others = nil, nil, nil
		PP.WindowGuides = nil
		local x, y = self:GetPos()
		local w, h = self:GetSize()
		if resize and resize.newCrop then Layout.SetCrop(self.id, resize.index, resize.newCrop) end
		if zone then
			-- Let go at an edge: the window fills the half, quarter or whole of the screen shown there.
			if self.rec.state == PP.State.ROLLED then Layout.ToggleRoll(self.id) end
			Layout.SetGeometry(self.id, zone.x, zone.y, zone.w, zone.h)
			return
		end
		if self.rec.state == PP.State.ROLLED then h = self.rec.h end
		Layout.SetGeometry(self.id, x, y, w, h)
	end
end

-- ── Auto-size ─────────────────────────────────────────

-- Fits the window to its shown tab's content, animated, then measures once more when the animation ends
-- (as v1: panels often settle after the first resize). Cropped tabs keep their size, and so do embedded
-- panels: their size is their addon's, and measuring them would lay out controls that aren't ours.
function PANEL:AutoSize(settle)
	local tab = self:ShownTab()
	local host = tab and self.hosts[tab.src]
	if not host or tab.crop or tab.adopt or self.rec.state == PP.State.ROLLED then return end
	if self.rec.state == PP.State.MAXIMIZED then
		Layout.ToggleMaximize(self.id)
		self:ApplyRecord()
	end
	local nw, nh, ref = host:NaturalSize()
	if not nh then return end

	-- Within the area windows may use (the taskbar and its side), not the whole screen.
	local _, _, uw, uh = Geom.Usable()
	local w, h = self:GetSize()
	local newW = w
	if nw then
		newW = math.Clamp(nw + (w - ref:GetWide()) + S(16), MIN_W, math.floor(uw * AUTOSIZE_MAX_W))
		if math.abs(newW - w) <= S(AUTOSIZE_DEADBAND) then newW = w end
	end
	local newH = math.Clamp(nh + (h - ref:GetTall()) + S(4), MIN_H, math.floor(uh * AUTOSIZE_MAX_H))
	if newW == w and math.abs(newH - h) <= S(2) then return end

	local x, y = self:GetPos()
	x, y, newW, newH = Geom.Fit(x, y, newW, newH, Geom.Usable())
	Layout.SetGeometry(self.id, x, y, newW, newH, true)
	if settle then return end
	self.animating = true
	self:MoveTo(x, y, AUTOSIZE_ANIM, 0, -1)
	self:SizeTo(newW, newH, AUTOSIZE_ANIM, 0, -1, function()
		if not IsValid(self) then return end
		self.animating = false
		self:ApplyRecord()
		self:AutoSize(true)
	end)
end

-- ── Opacity ─────────────────────────────────────────────────

-- To alpha (0-255), from from if given (a window that appears starts at 0), over FADE_TIME; at once
-- with the animations setting off. Think only runs while the window is shown, which is when it fades.
function PANEL:FadeTo(alpha, from)
	if not Settings.Get("animations") then
		self.fade = nil
		self:SetAlpha(alpha)
		return
	end
	if from then self:SetAlpha(from) end
	local now = self:GetAlpha()
	if now == alpha then
		self.fade = nil
		return
	end
	self.fade = { from = now, to = alpha, start = RealTime() }
end

function PANEL:Think()
	if self.rec and self.rec.fitHeight then self:KeepFitted() end
	local fade = self.fade
	if not fade then return end
	local f = math.min((RealTime() - fade.start) / FADE_TIME, 1)
	self:SetAlpha(math.Round(Lerp(f, fade.from, fade.to)))
	if f >= 1 then self.fade = nil end
end

-- A window kept fitted: every FIT_LOOK seconds its content's height is measured, and the window takes
-- it when it moved past the deadband. It grows down from its top edge; Layout moves it up near the
-- bottom of the screen. Not while the player moves, resizes or crops it, nor for what AutoSize leaves.
function PANEL:KeepFitted()
	local now = RealTime()
	if now < (self.nextFit or 0) then return end
	self.nextFit = now + FIT_LOOK
	local record = self.rec
	local tab = self:ShownTab()
	local host = tab and self.hosts[tab.src]
	if not host or tab.crop or tab.adopt or record.state ~= PP.State.NORMAL or self.drag or self.resize
		or self.animating or self.editing then
		return
	end
	local _, nh, ref = host:NaturalSize()
	if not nh then return end
	local _, _, _, uh = Geom.Usable()
	local w, h = self:GetSize()
	local newH = math.Clamp(nh + (h - ref:GetTall()) + S(4), MIN_H, math.floor(uh * AUTOSIZE_MAX_H))
	if math.abs(newH - h) <= S(AUTOSIZE_DEADBAND) then return end
	Layout.SetGeometry(self.id, record.x, record.y, w, newH, true)
end

-- The wheel over the header sets how see-through the window is while the cursor is away (its idle
-- opacity), a tenth per notch; the new value shows on the header for a moment.
function PANEL:OnMouseWheeled(delta)
	if self:Zone(self:CursorPos()) ~= "header" or not self.rec then return end
	local idle = Settings.Get("idleOpacity") / 100
	local now = self.rec.opacity or idle
	local new = math.Clamp(math.Round((now + delta * WHEEL_STEP) * 10) / 10, WHEEL_MIN, 1)
	-- Back at the setting, the window follows the setting again.
	if math.abs(new - idle) < 0.001 then new = nil end
	Layout.SetOpacity(self.id, new)
	self.wheelNote = {
		text = PP.L("note.idle_opacity", math.Round((new or idle) * 100)),
		endsAt = RealTime() + WHEEL_NOTE_TIME
	}
	return true
end

-- ── Painting ────────────────────────────────────────────────

-- The glyphs are drawn with lines S(1) pixels thick, so they keep their shape at every scale.
local function paintButton(self, name, w, color)
	local bw, bh, by = S(BTN_W), S(BTN_H), S(BTN_Y)
	local bx = w - 2 - bw * BUTTON_SLOT[name]
	local hovered = self.hover == name
	if hovered then
		draw.RoundedBox(S(3), bx + 1, by + 1, bw - 2, bh - 2, name == "close" and Theme.chromeClose
			or Theme.chromeHover)
		if name == "close" then color = color_white end
	end
	surface.SetDrawColor(color.r, color.g, color.b, 235)
	local cx, cy = bx + math.floor(bw / 2), by + math.floor(bh / 2)
	local line = S(1)
	if name == "min" then
		surface.DrawRect(cx - S(5), cy + S(4), S(11), S(2))
	elseif name == "max" then
		if self.rec.state == PP.State.MAXIMIZED then
			surface.DrawOutlinedRect(cx - S(5), cy - S(1), S(8), S(8), line)
			surface.DrawOutlinedRect(cx - S(1), cy - S(5), S(8), S(8), line)
		else
			surface.DrawOutlinedRect(cx - S(5), cy - S(5), S(11), S(11), line)
		end
	else
		local r = S(4)
		for i = 0, line - 1 do
			surface.DrawLine(cx - r + i, cy - r, cx + r + i, cy + r)
			surface.DrawLine(cx - r + i, cy + r, cx + r + i, cy - r)
		end
	end
end

function PANEL:Paint(w, h)
	local record = self.rec
	if not record then return end
	local colors = record.colors
	local bg = colors.bg or Settings.Get("colorBg")
	local header = colors.header or Settings.Get("colorHeader")
	local text = colors.text or Settings.Get("colorText")
	local interactive = Input.Interactive()
	if interactive then
		local lift = Theme.INTERACTIVE_LIFT
		header = Theme.Shade(header, lift[1], headerTint, lift[2], lift[3])
	end

	local radius, headerH = S(6), S(HEADER)
	draw.RoundedBox(radius, 0, 0, w, h, bg)
	local rolled = record.state == PP.State.ROLLED
	draw.RoundedBoxEx(radius, 0, 0, w, headerH, header, true, true, rolled, rolled)
	-- Up to the buttons (and the lock mark), not under them.
	local font = Theme.FONT_BOLD
	local room = w - S(10) - S(BTN_W) * #BUTTONS - S(record.locked and 22 or 8)
	draw.SimpleText(Theme.Fit(self.titleText, font, math.max(room, 0)), font, S(10), headerH / 2, text,
		TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

	if record.locked then
		surface.SetDrawColor(Theme.warning)
		surface.DrawRect(w - S(BTN_W) * #BUTTONS - S(14), S(9), S(6), S(6))
	end
	if interactive then
		surface.SetDrawColor(Theme.chromeInteractive)
		surface.DrawRect(w - S(6), h - S(6), S(4), S(1))
		surface.DrawRect(w - S(6), h - S(4), S(1), S(2))
	end
	for _, name in ipairs(BUTTONS) do paintButton(self, name, w, text) end
	local note = self.wheelNote
	if note and RealTime() < note.endsAt then
		draw.SimpleText(note.text, Theme.FONT_BOLD, w - S(BTN_W) * #BUTTONS - S(10), headerH / 2, Theme.cardAction,
			TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
	end
end

-- Keyboard focus ring, focused control and hint.
function PANEL:PaintOver(w, h)
	PP.Nav.PaintWindow(self, w, h)
end

vgui.Register("PinnedPanelsWindow", PANEL, "EditablePanel")

-- While a window is moved or resized: the lines it lines up with, across the screen, and where it would
-- be tiled at an edge. Over everything, since they run past every window.
hook.Add("DrawOverlay", "PinnedPanels.WindowGuides", function()
	local guides = PP.WindowGuides
	if not guides then return end
	if guides.zone then
		local z = guides.zone
		surface.SetDrawColor(Theme.tileFill)
		surface.DrawRect(z.x, z.y, z.w, z.h)
		surface.SetDrawColor(Theme.accent)
		surface.DrawOutlinedRect(z.x, z.y, z.w, z.h, S(2))
		return
	end
	surface.SetDrawColor(Theme.snapGuide)
	local line = S(1)
	for _, x in ipairs(guides.xs or {}) do surface.DrawRect(x, 0, line, ScrH()) end
	for _, y in ipairs(guides.ys or {}) do surface.DrawRect(0, y, ScrW(), line) end
end)
