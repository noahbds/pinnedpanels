-- PinnedPanelsTaskbar: the pinned windows as entries along one screen edge. Every window
-- has one (or only the minimized ones, by setting): the one in front is marked, minimized and hidden
-- ones are dimmed, and a pin waiting for its addon's window says so. A click does what the entry needs:
-- bring to the front, minimize, restore, show, or open. The bar is as long as its entries, so the rest
-- of the edge stays the game's; entries that don't fit shrink, then scroll. Shown while windows are
-- interactive, fades with RealFrameTime and can slide away until the cursor comes near.
-- Entries, labels, icons and the tooltip are worked out on changes, never while painting.

local PP = PinnedPanels
local Layout, Settings, Input, Theme = PP.Layout, PP.Settings, PP.Input, PP.Theme

local FADE_SPEED, SLIDE_SPEED = 6, 8

-- Sizes in design pixels, and the same in screen pixels at the UI scale (worked out again when it changes).
local DESIGN = {
	PAD = 4,
	GAP = 4,
	ICON = 16,
	START = 6,
	EDGE = 8,
	ICON_GAP = 6,
	LABEL_END = 8,
	MIN_ENTRY = 40,
	MAX_ENTRY = 180,
	ICON_ONLY = 30,
	LABEL_ROOM = 24,
	LABEL_MIN = 72,
	SHRINK_STEP = 4,
	PEEK = 4,
	REVEAL_MARGIN = 6,
	WHEEL_STEP = 60,
	ARROW = 12,
	MARK = 2,
	RADIUS = 6,
	ENTRY_RADIUS = 4,
	TIP_PAD = 7,
	TIP_GAP = 8,
	SCREEN_MARGIN = 4,
}
local PAD, GAP, ICON, START, EDGE, ICON_GAP, LABEL_END
local MIN_ENTRY, MAX_ENTRY, ICON_ONLY, LABEL_ROOM, LABEL_MIN, SHRINK_STEP
local PEEK, REVEAL_MARGIN, WHEEL_STEP, ARROW, MARK, RADIUS, ENTRY_RADIUS
local TIP_PAD, TIP_GAP, SCREEN_MARGIN
local function rescale()
	local S, d = Theme.S, DESIGN
	PAD, GAP, ICON, START, EDGE, ICON_GAP, LABEL_END = S(d.PAD), S(d.GAP), S(d.ICON), S(d.START), S(d.EDGE),
		S(d.ICON_GAP), S(d.LABEL_END)
	MIN_ENTRY, MAX_ENTRY, ICON_ONLY, LABEL_ROOM, LABEL_MIN, SHRINK_STEP = S(d.MIN_ENTRY), S(d.MAX_ENTRY),
		S(d.ICON_ONLY), S(d.LABEL_ROOM), S(d.LABEL_MIN), S(d.SHRINK_STEP)
	PEEK, REVEAL_MARGIN, WHEEL_STEP, ARROW, MARK, RADIUS, ENTRY_RADIUS = S(d.PEEK), S(d.REVEAL_MARGIN),
		S(d.WHEEL_STEP), S(d.ARROW), S(d.MARK), S(d.RADIUS), S(d.ENTRY_RADIUS)
	TIP_PAD, TIP_GAP, SCREEN_MARGIN = S(d.TIP_PAD), S(d.TIP_GAP), S(d.SCREEN_MARGIN)
end
rescale()
local thickness = PP.Util.TaskbarThickness

-- How strongly an entry's icon and label show, by state.
local DIM = { shown = 255, minimized = 165, hidden = 105, waiting = 105 }
local ALIGN = { start = 0, center = 0.5, ["end"] = 1 }

local function horizontal()
	local side = Settings.Get("taskbarSide")
	return side == "bottom" or side == "top"
end


-- Two characters for an entry without room for its label, so that sixty tool windows aren't sixty
-- wrenches: the first letters of its first two words that count ("Data - Plug/Socket" is DP,
-- "Paramètres du serveur" Ps), or its first two letters when it is one word. Characters are whole.
-- A word: letters and digits, and any byte of a character outside ASCII (an accented letter).
local WORD = "[%w" .. string.char(128) .. "-" .. string.char(255) .. "]+"
local function initials(title)
	local first, second
	for word in title:gmatch(WORD) do
		local chars = {}
		for char in word:gmatch(utf8.charpattern) do chars[#chars + 1] = char end
		if not first then
			first = chars
		elseif #chars >= 3 or not second then
			second = chars
			if #chars >= 3 then break end
		end
	end
	if not first then return "" end
	if second and #second >= 3 then return first[1] .. second[1] end
	return first[1] .. (first[2] or (second and second[1]) or "")
end

-- What a window's entry says about it, or nil when it has none: "shown", "minimized", "hidden" (held
-- back or hidden by the player) or "waiting" (a pin whose addon's window isn't open).
local function stateOf(record)
	local Desktop = PP.Desktop
	if #record.tabs == 0 then return nil end
	if Desktop.heldBack[record.id] then return "hidden" end
	if not IsValid(Desktop.PanelOf(record.id)) then
		for _, tab in ipairs(record.tabs) do
			if tab.adopt then return "waiting" end
		end
		return nil -- a tool that isn't installed any more: nothing to bring back
	end
	return record.state == PP.State.MINIMIZED and "minimized" or "shown"
end

local BAR = {}

function BAR:Init()
	hook.Add("PinnedPanelsScaleChanged", self, function()
		rescale()
		self:LayoutEntries()
		self:Place()
	end)
	self.items, self.entries = {}, {}
	self.fade, self.slide, self.scroll, self.maxScroll, self.length = 0, 0, 0, 0, 0
	self:SetAlpha(0)
end

-- items: every entry, in order. entries: the ones keyboard navigation goes through, which are those
-- that aren't on screen as windows (the same tables, so the ring is drawn where the entry is).
function BAR:RefreshEntries()
	local items, entries = {}, {}
	-- Switched off, the bar is still there for minimized windows (Desktop.UpdateTaskbar), and only those.
	local all = Settings.Get("taskbar") and Settings.Get("taskbarShow") == "all"
	for _, record in ipairs(Layout.Windows()) do
		local state = stateOf(record)
		local away = state == "minimized"
		if state and (all or away) then
			local title = Layout.Title(record)
			local item = {
				id = record.id,
				title = title,
				state = state,
				icon = Theme.Icon((Theme.KIND[Layout.Kind(record)] or Theme.KIND.tool).icon),
				sort = PP.Util.SortKey(title),
				short = initials(title)
			}
			items[#items + 1] = item
			if away then entries[#entries + 1] = item end
		end
	end
	local function byTitle(a, b)
		if a.sort ~= b.sort then return a.sort < b.sort end
		return a.id < b.id
	end
	table.sort(items, byTitle)
	table.sort(entries, byTitle)
	self.items, self.entries = items, entries
	self.hover, self.tip = nil, nil
	self:LayoutEntries()
	self:Place()
	self:ShowIfNeeded()
end

-- Entry rectangles and truncated labels, measured once per change. Along a horizontal bar an entry is
-- as wide as its label; when they don't all fit they shrink together, down to the icon alone, and
-- what still doesn't fit scrolls.
function BAR:LayoutEntries()
	local size, horiz = thickness(), horizontal()
	local labels = Settings.Get("taskbarLabels") and horiz
	local cell = size - PAD * 2
	local n = #self.items
	surface.SetFont(Theme.FONT_TASKBAR)

	local total = 0
	for _, taskbarItem in ipairs(self.items) do
		taskbarItem.textW = labels and surface.GetTextSize(taskbarItem.title) or 0
		taskbarItem.len = labels and math.Clamp(ICON + ICON_GAP + taskbarItem.textW + PAD * 3, MIN_ENTRY, MAX_ENTRY)
			or (horiz and ICON_ONLY or cell)
		total = total + taskbarItem.len
	end
	local gaps = GAP * math.max(n - 1, 0)
	local room = (horiz and ScrW() or ScrH()) - EDGE * 2 - START * 2
	if labels and total + gaps > room then
		-- Like tabs in a browser: no entry wider than a common limit, the widest that lets them all
		-- fit. Under LABEL_MIN a label is three letters and two dots: then none has one, and each
		-- shows its initials instead.
		local limit = MAX_ENTRY
		while limit >= LABEL_MIN do
			total = 0
			for _, taskbarItem in ipairs(self.items) do total = total + math.min(taskbarItem.len, limit) end
			if total + gaps <= room then break end
			limit = limit - SHRINK_STEP
		end
		labels = limit >= LABEL_MIN
		total = 0
		for _, taskbarItem in ipairs(self.items) do
			taskbarItem.len = labels and math.min(taskbarItem.len, limit) or ICON_ONLY
			total = total + taskbarItem.len
		end
	end
	total = total + gaps
	self.maxScroll = math.max(total - room, 0)
	self.scroll = math.Clamp(self.scroll, 0, self.maxScroll)
	self.length = math.min(total, room) + START * 2

	local offset = START - self.scroll
	for _, taskbarItem in ipairs(self.items) do
		if horiz then
			taskbarItem.x, taskbarItem.y, taskbarItem.w, taskbarItem.h = offset, PAD, taskbarItem.len, cell
		else
			taskbarItem.x, taskbarItem.y, taskbarItem.w, taskbarItem.h = PAD, offset, cell, taskbarItem.len
		end
		offset = offset + taskbarItem.len + GAP
		taskbarItem.label = nil
		local space = taskbarItem.len - ICON - PAD * 2 - LABEL_END
		-- Room for the whole label, or for enough of it to be worth cutting.
		if labels and space >= math.min(taskbarItem.textW, LABEL_ROOM) then
			taskbarItem.label = Theme.Fit(taskbarItem.title, Theme.FONT_TASKBAR, space)
		end
	end
end

-- Along the chosen edge, where the alignment puts it, pushed off-screen by the slide amount (auto-hide).
function BAR:Place()
	local size, side = thickness(), Settings.Get("taskbarSide")
	local sw, sh = ScrW(), ScrH()
	local hide = math.floor((size - PEEK) * self.slide)
	local along = ALIGN[Settings.Get("taskbarAlign")] or 0.5
	if side == "top" or side == "bottom" then
		local x = math.floor(EDGE + (sw - EDGE * 2 - self.length) * along)
		self:SetSize(self.length, size)
		self:SetPos(x, side == "top" and -hide or sh - size + hide)
	else
		local y = math.floor(EDGE + (sh - EDGE * 2 - self.length) * along)
		self:SetSize(size, self.length)
		self:SetPos(side == "left" and -hide or sw - size + hide, y)
	end
end

function BAR:OnScreenSizeChanged()
	self:LayoutEntries()
	self:Place()
end

-- Shown while windows are interactive, or while keyboard navigation is on the bar (its zone).
local function isWanted(self)
	return #self.items > 0 and (Input.Interactive() or PP.Nav.state == "taskbar")
end

-- Think only runs while visible; this makes the bar visible when it has something to fade to.
function BAR:ShowIfNeeded()
	if isWanted(self) then self:SetVisible(true) end
end

local function cursorNearEdge()
	local size, side = thickness(), Settings.Get("taskbarSide")
	local mx, my = input.GetCursorPos()
	if side == "top" then return my <= size + REVEAL_MARGIN end
	if side == "left" then return mx <= size + REVEAL_MARGIN end
	if side == "right" then return mx >= ScrW() - size - REVEAL_MARGIN end
	return my >= ScrH() - size - REVEAL_MARGIN
end

function BAR:Think()
	local dt = RealFrameTime()
	local interactive = Input.Interactive()
	local target = isWanted(self) and 1 or 0
	self.fade = math.Approach(self.fade, target, FADE_SPEED * dt)
	-- Told to the engine when they change, not sixty times a second.
	local alpha = math.Round(self.fade * 255)
	if alpha ~= self.alphaSet then
		self.alphaSet = alpha
		self:SetAlpha(alpha)
	end

	local collapse = Settings.Get("taskbarAutoHide") and PP.Nav.state ~= "taskbar"
		and not (interactive and cursorNearEdge())
	local slide = math.Approach(self.slide, collapse and 1 or 0, SLIDE_SPEED * dt)
	if slide ~= self.slide then
		self.slide = slide
		self:Place()
	end

	local mouse = interactive and self.fade > 0.05
	if mouse ~= self.mouseSet then
		self.mouseSet = mouse
		self:SetMouseInputEnabled(mouse)
	end
	if self.fade == 0 and target == 0 then
		self:SetHover(nil)
		self:SetVisible(false)
	end
end

function BAR:EntryAt(x, y)
	for i, taskbarItem in ipairs(self.items) do
		if x >= taskbarItem.x and x < taskbarItem.x + taskbarItem.w and y >= taskbarItem.y
			and y < taskbarItem.y + taskbarItem.h then
			return i
		end
	end
end

-- What a click on an entry does, as a string key: also the tooltip's second half.
local function actionOf(taskbarItem)
	if taskbarItem.state == "shown" then return PP.Desktop.focused == taskbarItem.id and "minimize" or "front" end
	if taskbarItem.state == "hidden" then return "show" end
	if taskbarItem.state == "waiting" then return "open" end
	return "restore"
end

-- The tooltip is measured when the hovered entry changes, not while painting.
function BAR:SetHover(i)
	if self.hover == i then return end
	self.hover = i
	local taskbarItem = i and self.items[i]
	if not taskbarItem then
		self.tip = nil
		return
	end
	local text = taskbarItem.title
	-- One phrase of two or three parts, so a translation can order them: name, state, what a click does.
	local click = PP.L("tb.click." .. actionOf(taskbarItem))
	if taskbarItem.state ~= "shown" then
		text = PP.L("tb.tip_state", text, PP.L("tb.state." .. taskbarItem.state), click)
	else
		text = PP.L("tb.tip", text, click)
	end
	surface.SetFont(Theme.FONT_TASKBAR)
	self.tip = text
	self.tipW, self.tipH = surface.GetTextSize(text)
end

function BAR:OnCursorMoved(x, y)
	self:SetHover(self:EntryAt(x, y))
end

function BAR:OnCursorExited()
	self:SetHover(nil)
end

-- A waiting pin's window is opened the way its pin says, if it says: this is a click.
local function open(taskbarItem)
	local record = Layout.Get(taskbarItem.id)
	for _, tab in ipairs(record and record.tabs or {}) do
		if tab.adopt and not PP.Recipes.IsLive(record, tab) then
			if PP.Recipes.CanOpen(tab.adopt) then return PP.Recipes.Open(record, tab) end
			return PP.Notify("hint", PP.L("tb.waiting_hint", taskbarItem.title))
		end
	end
end

function BAR:OnMousePressed(code)
	local i = self:EntryAt(self:CursorPos())
	local taskbarItem = i and self.items[i]
	if not taskbarItem then return end
	local Desktop = PP.Desktop
	-- Ctrl-click picks entries, and a right-click on one of several picked is about all of them.
	if code == MOUSE_LEFT and Input.CtrlHeld() then
		PP.Batch.Toggle(taskbarItem.id)
		return
	end
	if code == MOUSE_RIGHT and PP.Batch.IsSelected(taskbarItem.id) and PP.Batch.Count() > 1 then
		return PP.Actions.OpenBatchMenu(PP.Batch.Ids())
	end
	if code == MOUSE_RIGHT then
		-- A window that is away (minimized, held back, waiting for its addon) has the bar's own menu; one
		-- on screen has its window menu.
		if taskbarItem.state ~= "shown" then return PP.Actions.OpenTaskbarMenu(taskbarItem.id) end
		return PP.Actions.OpenWindowMenu(taskbarItem.id)
	end
	if code == MOUSE_MIDDLE then
		-- Away or back: the middle button does what a click does, except that it never brings to the front.
		if taskbarItem.state == "shown" then
			Layout.Minimize(taskbarItem.id)
		elseif taskbarItem.state == "waiting" then
			open(taskbarItem)
		else
			Desktop.RestoreAndFront(taskbarItem.id)
		end
		return
	end
	if code ~= MOUSE_LEFT then return end
	local action = actionOf(taskbarItem)
	if action == "minimize" then
		Layout.Minimize(taskbarItem.id)
	elseif action == "front" then
		Desktop.Front(taskbarItem.id)
	elseif action == "show" then
		Desktop.RestoreAndFront(taskbarItem.id)
	elseif action == "open" then
		open(taskbarItem)
	else
		Desktop.RestoreAndFront(taskbarItem.id)
	end
	-- What the entry does next has changed with it.
	self.hover = nil
	self:SetHover(i)
end

-- More entries than fit: the wheel moves along them.
function BAR:OnMouseWheeled(delta)
	if self.maxScroll <= 0 then return end
	self.scroll = math.Clamp(self.scroll - delta * WHEEL_STEP, 0, self.maxScroll)
	self:LayoutEntries()
	self.hover = nil
	self:SetHover(self:EntryAt(self:CursorPos()))
	return true
end

local function mark(side, taskbarItem, color, share)
	surface.SetDrawColor(color)
	if side == "bottom" or side == "top" then
		local w = math.floor(taskbarItem.w * share)
		surface.DrawRect(taskbarItem.x + math.floor((taskbarItem.w - w) / 2), side == "bottom"
			and taskbarItem.y + taskbarItem.h - MARK or taskbarItem.y, w, MARK)
	else
		local h = math.floor(taskbarItem.h * share)
		surface.DrawRect(side == "left" and taskbarItem.x or taskbarItem.x + taskbarItem.w - MARK,
			taskbarItem.y + math.floor((taskbarItem.h - h) / 2), MARK, h)
	end
end

function BAR:Paint(w, h)
	local side = Settings.Get("taskbarSide")
	-- Rounded on the side away from the screen edge.
	draw.RoundedBoxEx(RADIUS, 0, 0, w, h, Settings.Get("taskbarColorBg"),
		side == "bottom" or side == "right", side == "bottom" or side == "left", side == "top" or side == "right",
		side == "top" or side == "left")

	local accent, text = Settings.Get("taskbarColorAccent"), Settings.Get("taskbarColorText")
	local focused = PP.Desktop.focused
	local selected = PP.Batch.selected
	for i, taskbarItem in ipairs(self.items) do
		local hovered = self.hover == i
		local front = taskbarItem.state == "shown" and focused == taskbarItem.id
		draw.RoundedBox(ENTRY_RADIUS, taskbarItem.x, taskbarItem.y, taskbarItem.w, taskbarItem.h, (hovered or front)
			and Theme.taskbarEntryHover or Theme.taskbarEntry)
		-- The window in front has a full mark, the others on screen a short one, a waiting pin its own.
		if front then
			mark(side, taskbarItem, accent, 1)
		elseif taskbarItem.state == "shown" then
			mark(side, taskbarItem, accent, 0.35)
		elseif taskbarItem.state == "waiting" then
			mark(side, taskbarItem, Theme.warning, 0.35)
		end
		if selected[taskbarItem.id] then
			surface.SetDrawColor(accent)
			surface.DrawOutlinedRect(taskbarItem.x, taskbarItem.y, taskbarItem.w, taskbarItem.h, 1)
		end
		local dim = hovered and 255 or DIM[taskbarItem.state]
		local c = hovered and Theme.textBright or text
		if taskbarItem.label then
			local iconX = taskbarItem.x + PAD + MARK
			surface.SetMaterial(taskbarItem.icon)
			surface.SetDrawColor(255, 255, 255, dim)
			surface.DrawTexturedRect(iconX, taskbarItem.y + math.floor((taskbarItem.h - ICON) / 2), ICON, ICON)
			surface.SetAlphaMultiplier(dim / 255)
			draw.SimpleText(taskbarItem.label, Theme.FONT_TASKBAR, iconX + ICON + ICON_GAP,
				taskbarItem.y + taskbarItem.h / 2,
				c, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
			surface.SetAlphaMultiplier(1)
		else
			-- No room for a label: its initials say more than the icon of its kind.
			surface.SetAlphaMultiplier(dim / 255)
			draw.SimpleText(taskbarItem.short, Theme.FONT_TASKBAR, taskbarItem.x + taskbarItem.w / 2,
				taskbarItem.y + taskbarItem.h / 2, c, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
			surface.SetAlphaMultiplier(1)
		end
	end

	-- More that way.
	if self.maxScroll > 0 then
		local horiz = side == "bottom" or side == "top"
		local bg = Settings.Get("taskbarColorBg")
		if self.scroll > 0 then
			draw.RoundedBox(0, 0, 0, horiz and ARROW or w, horiz and h or ARROW, bg)
			draw.SimpleText(horiz and "<" or "^", Theme.FONT_TASKBAR, horiz and ARROW / 2 or w / 2, horiz and h / 2
				or ARROW / 2, accent, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		end
		if self.scroll < self.maxScroll then
			draw.RoundedBox(0, horiz and w - ARROW or 0, horiz and 0 or h - ARROW, horiz and ARROW or w, horiz and h
				or ARROW, bg)
			draw.SimpleText(horiz and ">" or "v", Theme.FONT_TASKBAR, horiz and w - ARROW / 2 or w / 2, horiz and h / 2
				or h - ARROW / 2, accent, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		end
	end
end

-- A bubble beside the bar, over whatever is there: the bar itself is too thin to hold it.
local function bubble(self, taskbarItem, textW, textH, paint)
	local side = Settings.Get("taskbarSide")
	local bw, bh = textW + TIP_PAD * 2, textH + TIP_PAD * 2
	local sx, sy = self:LocalToScreen(0, 0)
	local m = SCREEN_MARGIN
	local bx, by
	if horizontal() then
		bx = math.Clamp(taskbarItem.x + taskbarItem.w / 2 - bw / 2, m - sx, ScrW() - bw - m - sx)
		by = side == "top" and taskbarItem.y + taskbarItem.h + TIP_GAP or taskbarItem.y - bh - TIP_GAP
	else
		by = math.Clamp(taskbarItem.y + taskbarItem.h / 2 - bh / 2, m - sy, ScrH() - bh - m - sy)
		bx = side == "left" and taskbarItem.x + taskbarItem.w + TIP_GAP or taskbarItem.x - bw - TIP_GAP
	end
	local old = DisableClipping(true)
	paint(bx, by, bw, bh)
	DisableClipping(old) -- the tooltip stands past the bar's edge
end

-- The keyboard's entry: a ring and a tooltip ("title · Enter to restore"). Else the mouse's: what the
-- entry is and what a click on it does.
function BAR:PaintOver(w, h)
	local Nav = PP.Nav
	local accent = Settings.Get("taskbarColorAccent")
	local function box(text)
		return function(bx, by, bw, bh)
			draw.RoundedBox(ENTRY_RADIUS, bx, by, bw, bh, Theme.popupBg)
			surface.SetDrawColor(accent)
			surface.DrawOutlinedRect(bx, by, bw, bh, 1)
			draw.SimpleText(text, Theme.FONT_TASKBAR, bx + TIP_PAD, by + bh / 2, Theme.textBright, TEXT_ALIGN_LEFT,
				TEXT_ALIGN_CENTER)
		end
	end
	local taskbarItem = Nav.state == "taskbar" and self.entries[Nav.taskIndex or 0]
	if taskbarItem then
		surface.SetDrawColor(Theme.focusRing)
		surface.DrawOutlinedRect(taskbarItem.x - MARK, taskbarItem.y - MARK, taskbarItem.w + MARK * 2,
			taskbarItem.h + MARK * 2, MARK)
	end
	-- The mouse's tooltip wins while it is over an entry: that is where the player is looking.
	local over = self.hover and self.items[self.hover]
	if over and self.tip then return bubble(self, over, self.tipW, self.tipH, box(self.tip)) end
	if taskbarItem then bubble(self, taskbarItem, Nav.hintW, Nav.hintH, box(Nav.hint)) end
end

vgui.Register("PinnedPanelsTaskbar", BAR, "EditablePanel")
