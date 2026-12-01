-- Tabs. PinnedPanelsTabStrip shows a window's tabs when it has two or more.
-- PinnedPanelsTabHost holds one tab's content: built when first shown, one per frame, with an
-- optional filter bar, remembered category collapse, the size measurement behind
-- auto-size and a banner when the server restricts the tool. Its PinnedPanelsClip crops by moving the content inside
-- it, never by reparenting.
-- PinnedPanelsScroll throttles layout.

local PP = PinnedPanels
local Layout, Sources, Theme = PP.Layout, PP.Sources, PP.Theme

-- ── PinnedPanelsScroll ──────────────────────────────────────
-- Tool panels invalidate their scroll panel in storms while they build. Layout runs at most once per
-- THROTTLE seconds, and a skipped layout always runs later (trailing edge), unlike v1's leading-edge wrapper.

local THROTTLE = 0.1
local RESTRICT_EVERY = 1.5
local MAX_REVIVALS = 3

local SCROLL = {}

function SCROLL:PerformLayout(w, h)
	local now = RealTime()
	if now < (self.nextLayout or 0) then
		self.layoutPending = true
		return
	end
	self.nextLayout = now + THROTTLE
	self.layoutPending = false
	baseclass.Get("DScrollPanel").PerformLayout(self, w, h)
end

function SCROLL:Think()
	local base = baseclass.Get("DScrollPanel")
	if base.Think then base.Think(self) end
	if self.layoutPending and RealTime() >= self.nextLayout then self:InvalidateLayout() end
end

vgui.Register("PinnedPanelsScroll", SCROLL, "DScrollPanel")

-- ── PinnedPanelsTabStrip ────────────────────────────────────

-- Design pixels, drawn through S.
local S = Theme.S
local STRIP_H, TAB_PAD, TAB_GAP, TAB_MIN = 22, 10, 2, 40
local FILTER_H = 22

local STRIP = {}

function STRIP:Init()
	self:ApplyScale()
	hook.Add("PinnedPanelsScaleChanged", self, self.ApplyScale)
	self.items = {}
end

function STRIP:ApplyScale()
	self:SetTall(S(STRIP_H))
	self:DockMargin(0, 0, 0, S(2))
	self:InvalidateLayout()
end

-- items: the window's available tabs, each { index (in rec.tabs), title }.
function STRIP:Setup(record, items, shownIndex)
	self.rec, self.items, self.shown = record, items, shownIndex
	-- Laid out now, not next frame: a cursor move can come first (a click on a tab sets it up again while
	-- the strip holds the mouse), and would meet tabs with no place yet.
	self:InvalidateLayout(true)
end

-- Tabs share the width in proportion to their titles; titles are cut to fit here, not while painting.
function STRIP:PerformLayout(w)
	local font, pad, gap = Theme.FONT_BOLD, S(TAB_PAD), S(TAB_GAP)
	surface.SetFont(font)
	local total = 0
	for _, tabItem in ipairs(self.items) do
		tabItem.natural = surface.GetTextSize(tabItem.title) + pad * 2
		total = total + tabItem.natural + gap
	end
	local shrink = total > w and w / total or 1
	local x = 0
	for _, tabItem in ipairs(self.items) do
		tabItem.x, tabItem.w = x, math.max(S(TAB_MIN), math.floor(tabItem.natural * shrink))
		tabItem.label = Theme.Fit(tabItem.title, font, tabItem.w - pad * 2)
		x = x + tabItem.w + gap
	end
end

function STRIP:ItemAt(x)
	for _, tabItem in ipairs(self.items) do
		if tabItem.x and x >= tabItem.x and x < tabItem.x + tabItem.w then return tabItem end
	end
end

-- Where a tab dropped at x would go: the index (in rec.tabs) of the tab whose left half x is on, or past
-- the last one.
function STRIP:InsertIndex(x)
	for _, tabItem in ipairs(self.items) do
		if tabItem.x and x < tabItem.x + tabItem.w / 2 then return tabItem.index end
	end
	return #self.rec.tabs + 1
end

-- The x of the gap before the tab at index at (or after the last one), for the drop mark.
function STRIP:InsertX(at)
	local last
	for _, tabItem in ipairs(self.items) do
		if tabItem.x then
			if tabItem.index >= at then return tabItem.x - math.floor(S(TAB_GAP) / 2) end
			last = tabItem
		end
	end
	return last and last.x + last.w + math.floor(S(TAB_GAP) / 2) or 0
end

function STRIP:OnCursorMoved(x)
	self.hover = self:ItemAt(x)
	-- Held and moved far enough: the tab is dragged (tab_drag.lua).
	local press = self.press
	if press and not PP.TabDrag.active and PP.TabDrag.Moved(press.x, press.y) then
		PP.TabDrag.Start({ fromId = self.rec.id, index = press.index, title = press.title })
	end
end

function STRIP:OnCursorExited()
	self.hover = nil
end

function STRIP:OnMousePressed(code)
	local tabItem = self:ItemAt(self:CursorPos())
	if not tabItem then return end
	PP.Desktop.SetFocused(self.rec.id)
	if code == MOUSE_LEFT then
		Layout.Activate(self.rec.id, tabItem.index)
		local mx, my = input.GetCursorPos()
		self.press = { index = tabItem.index, title = tabItem.title, x = mx, y = my }
		self:MouseCapture(true)
	elseif code == MOUSE_RIGHT then
		PP.Actions.OpenTabMenu(self.rec.id, tabItem.index)
	end
end

function STRIP:OnMouseReleased(code)
	if code ~= MOUSE_LEFT or not self.press then return end
	self.press = nil
	self:MouseCapture(false)
	if PP.TabDrag.active then PP.TabDrag.Drop() end
end

function STRIP:OnRemove()
	if self.press and PP.TabDrag.active then PP.TabDrag.Cancel() end
end

function STRIP:Paint(w, h)
	local accent = self.rec.accent or Theme.groupAccent
	for _, tabItem in ipairs(self.items) do
		local active = tabItem.index == self.shown
		local bg = active and Theme.tabActive or (self.hover == tabItem and Theme.hover or Theme.tabIdle)
		draw.RoundedBoxEx(S(5), tabItem.x, 0, tabItem.w, h, bg, true, true, false, false)
		surface.SetDrawColor(accent.r, accent.g, accent.b, active and 255 or 80)
		if active then
			surface.DrawRect(tabItem.x, 0, tabItem.w, S(2))
		else
			surface.DrawRect(tabItem.x, h - S(1), tabItem.w, S(1))
		end
		draw.SimpleText(tabItem.label, Theme.FONT_BOLD, tabItem.x + tabItem.w / 2, h / 2,
			active and Theme.textBright or Theme.textSubtle, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
end

vgui.Register("PinnedPanelsTabStrip", STRIP, "Panel")

-- ── PinnedPanelsClip ────────────────────────────────────────
-- Uncropped, the content fills the clip. Cropped, the content keeps the clip's size plus the insets and
-- sits at (-l, -t), so the clip shows exactly the kept part.

-- The clip keeps mouse input on: panels take their parent's mouse-input state when they are created, so a
-- disabled clip would disable everything built inside it. The content covers it, so it never gets clicks.
local CLIP = {}

function CLIP:SetContent(content)
	self.content, self.docked = content, nil
	self:InvalidateLayout()
end

function CLIP:SetCrop(crop)
	local old = self.crop
	if old == crop
		or (old and crop and old.l == crop.l and old.t == crop.t and old.r == crop.r
			and old.b == crop.b) then
		return
	end
	self.crop = crop
	self:InvalidateLayout()
end

function CLIP:PerformLayout(w, h)
	local content, crop = self.content, self.crop
	if not IsValid(content) then return end
	if crop then
		if self.docked ~= false then
			content:Dock(NODOCK)
			self.docked = false
		end
		content:SetPos(-crop.l, -crop.t)
		content:SetSize(w + crop.l + crop.r, h + crop.t + crop.b)
	elseif self.docked ~= true then
		-- Docking is applied by our layout, which is this pass, so size it here too; later passes dock it.
		content:Dock(FILL)
		content:SetPos(0, 0)
		content:SetSize(w, h)
		self.docked = true
	end
end

vgui.Register("PinnedPanelsClip", CLIP, "Panel")

-- ── Walking foreign content ─────────────────────────────────
-- Tool panels are other addons' controls; these only read them, except the filter, which hides rows
-- and puts them back exactly (v1 behaviour).

local MAX_DEPTH = 14

local function isCategory(p)
	local header = PP.Compat.Header(p)
	return isfunction(p.GetExpanded) and isfunction(p.SetExpanded) and header ~= nil and header:IsVisible()
end

local function categories(root, out, depth)
	for _, child in ipairs(root:GetChildren()) do
		if isCategory(child) then out[#out + 1] = child end
		if depth < MAX_DEPTH then categories(child, out, depth + 1) end
	end
	return out
end

local function categoryLabel(cat)
	local text = PP.Compat.Header(cat):GetText()
	return isstring(text) and text ~= "" and text or nil
end

local function subtreeText(p, depth)
	local parts = {}
	if isfunction(p.GetText) then
		local t = p:GetText()
		if isstring(t) and t ~= "" then parts[#parts + 1] = t end
	end
	local niceName = PP.Compat.NiceName(p)
	if niceName then parts[#parts + 1] = niceName end
	if depth < 8 then
		for _, c in ipairs(p:GetChildren()) do parts[#parts + 1] = subtreeText(c, depth + 1) end
	end
	return table.concat(parts, "\n")
end

-- The first panel under root with a canvas (the tool panel's scroll panel), breadth first.
local function findCanvas(root)
	local queue, head = { root }, 1
	while queue[head] do
		local p = queue[head]
		head = head + 1
		if isfunction(p.GetCanvas) and IsValid(p:GetCanvas()) then return p, p:GetCanvas() end
		for _, c in ipairs(p:GetChildren()) do queue[#queue + 1] = c end
	end
end

local function unfilter(root, depth)
	for _, c in ipairs(root:GetChildren()) do
		if c.ppFiltered then
			c.ppFiltered = nil
			c:SetVisible(true)
			if c.ppSizeY ~= nil then c:SetSizeY(c.ppSizeY) end
			if c.ppTall then c:SetTall(c.ppTall) end
			c.ppSizeY, c.ppTall = nil, nil
			c:InvalidateLayout()
		end
		if c.ppFilterExpanded then
			c.ppFilterExpanded = nil
			c:SetExpanded(false)
		end
		if depth < MAX_DEPTH then unfilter(c, depth + 1) end
	end
end

-- DForm rows size themselves to their contents (DSizeToContents); that has to stop while hidden.
local function hideRow(p)
	p.ppFiltered = true
	p.ppTall = p.ppTall or p:GetTall()
	if isfunction(p.GetSizeY) and p.ppSizeY == nil then
		p.ppSizeY = p:GetSizeY()
		p:SetSizeY(false)
	end
	p:SetVisible(false)
	p:SetTall(0)
end

-- A category whose name doesn't match: its rows that don't match are hidden, and it is opened when one
-- does, else hidden itself.
local function filterCategory(row, match)
	local any = false
	for _, inner in ipairs(row:GetChildren()) do
		if inner ~= PP.Compat.Header(row) and inner:IsVisible() then
			if match(subtreeText(inner, 0)) then any = true else hideRow(inner) end
		end
	end
	if not any then
		hideRow(row)
	elseif not row:GetExpanded() then
		row:SetExpanded(true)
		row.ppFilterExpanded = true
	end
end

-- What holds the rows: a tool panel is usually one ControlPanel holding them.
local function rowParentOf(root)
	local visible = {}
	for _, k in ipairs(root:GetChildren()) do
		if k:IsVisible() then visible[#visible + 1] = k end
	end
	if #visible == 1 and #visible[1]:GetChildren() > 0 then return visible[1] end
	return root
end

-- Hides rows whose text doesn't match; a matching row inside a category opens the category.
local function filterContent(content, query)
	unfilter(content, 0)
	local scroll, canvas = findCanvas(content)
	local root = canvas or content
	query = string.Trim(query:lower())
	if query ~= "" then
		local function match(text) return text:lower():find(query, 1, true) ~= nil end
		local rowParent = rowParentOf(root)
		for _, row in ipairs(rowParent:GetChildren()) do
			if row:IsVisible() and row ~= PP.Compat.Header(rowParent) then
				if isCategory(row) and not match(categoryLabel(row) or "") then
					filterCategory(row, match)
				elseif not isCategory(row) and not match(subtreeText(row, 0)) then
					hideRow(row)
				end
			end
		end
		if rowParent ~= root then rowParent:InvalidateLayout(true) end
	end
	root:InvalidateChildren(true)
	root:InvalidateLayout(true)
	if scroll then scroll:InvalidateLayout(true) end
end

-- Auto-size measurement, as v1: the widest row's natural width and the lowest child's bottom.
local CLASS_MIN_W = { DNumSlider = 240, DColorMixer = 240, DComboBox = 180, DTextEntry = 160 }

local function textWidth(p)
	if not isfunction(p.GetText) or (isfunction(p.GetWrap) and p:GetWrap()) then return 0 end
	local text = p:GetText()
	if not isstring(text) or text == "" then return 0 end
	local font = isfunction(p.GetFont) and p:GetFont()
	if not (isstring(font) and pcall(surface.SetFont, font)) then surface.SetFont("DermaDefault") end
	local w = surface.GetTextSize(text)
	if w <= 0 then return 0 end
	return w + 16 + (PP.Compat.Image(p) and 24 or 0)
end

local function naturalWidth(p, depth)
	if depth > 12 or not p:IsVisible() then return 0 end
	local class = p.ClassName or p:GetClassName()
	if class:find("ScrollBar") or class:find("Grip") then return 0 end
	local w = math.max(textWidth(p), CLASS_MIN_W[class] or (class:find("Slider") and 240) or 0)
	for _, c in ipairs(p:GetChildren()) do
		local cw
		if c:GetDock() == NODOCK then
			cw = c:GetPos() + math.max(c:GetWide(), naturalWidth(c, depth + 1))
		else
			local ml, _, mr = c:GetDockMargin()
			cw = naturalWidth(c, depth + 1) + ml + mr
		end
		w = math.max(w, cw)
	end
	if w > 0 then
		local pl, _, pr = p:GetDockPadding()
		w = w + pl + pr
	end
	return w
end

local function bottomExtent(parent)
	local h = 0
	for _, c in ipairs(parent:GetChildren()) do
		if c:IsVisible() then
			c:InvalidateLayout(true)
			local _, y = c:GetPos()
			h = math.max(h, y + c:GetTall())
		end
	end
	return h
end

-- ── PinnedPanelsTabHost ─────────────────────────────────────

local HOST = {}

function HOST:Init()
	self.filter = self:Add("PinnedPanelsSearch")
	self.filter:Dock(TOP)
	self.filter:SetPlaceholderText(PP.L("filter.controls"))
	self.filter:SetVisible(false)
	self.filter.OnChange = function() self:ApplyFilter() end

	self.restrict = self:Add("DLabel")
	self.restrict:Dock(TOP)
	self.restrict:SetWrap(true)
	self.restrict:SetAutoStretchVertical(true)
	self.restrict:SetTextColor(Theme.danger)
	self.restrict:SetVisible(false)

	self.clip = self:Add("PinnedPanelsClip")
	self.clip:Dock(FILL)
	self:ApplyScale()
	hook.Add("PinnedPanelsScaleChanged", self, self.ApplyScale)
end

function HOST:ApplyScale()
	self.filter:SetTall(S(FILTER_H))
	self.filter:DockMargin(0, 0, 0, S(4))
	self.restrict:DockMargin(0, 0, 0, S(4))
	self.restrict:SetFont(Theme.FONT_DEFAULT)
end

function HOST:SetSource(src)
	self.src = src
end

-- Think only runs while the host is visible, so hidden tabs and minimized windows wait.
function HOST:Think()
	-- Content removed under us (a tab that reloads itself by removing its panel) is built again, on
	-- the second frame so whatever its addon puts in its place is cleared with it. Not for ever, and not
	-- for an embedded panel: its box going means its tab is going.
	if self.built and self.content and not IsValid(self.content) and not PP.Src.Is(self.src, "adopt") then
		self.dead = (self.dead or 0) + 1
		if self.dead % 2 == 0 and self.dead <= MAX_REVIVALS * 2 then self:MarkForRebuild() end
	end
	if not self.built and PP.Desktop.ClaimBuild() then self:Build() end
	if RealTime() >= (self.nextRestrict or 0) then
		self.nextRestrict = RealTime() + RESTRICT_EVERY
		self:CheckRestriction()
	end
end

-- Like the spawn menu, restrictions are polled while the tab is visible: toolmode_allow_* is replicated,
-- and change callbacks don't run for replicated convars on the client.
function HOST:CheckRestriction()
	local name = PP.Sources.ToolName(self.src)
	local text
	if name then
		local allow = GetConVar("toolmode_allow_" .. name)
		local ply = LocalPlayer()
		if allow and not allow:GetBool() then
			text = PP.L("restrict.disabled")
		elseif IsValid(ply) and not ply:HasWeapon("gmod_tool") then
			text = PP.L("restrict.no_toolgun")
		end
	end
	if text == self.restrictText then return end
	self.restrictText = text
	self.restrict:SetText(text or "")
	self.restrict:SetVisible(text ~= nil)
	self:InvalidateLayout()
end

function HOST:Build()
	self.built = true
	self:Unbuild()
	self.clip:Clear()
	-- Tabs usually build while their window is idle and ignoring the mouse. Panels take their parent's
	-- mouse-input state when created, so the chain the content is built under must accept the mouse now;
	-- the window gets its own state back afterwards (the desktop sets it from cursor mode).
	local windowPanel = self:GetParent()
	local winMouse = windowPanel:IsMouseInputEnabled()
	windowPanel:SetMouseInputEnabled(true)
	self:SetMouseInputEnabled(true)
	self.filter:SetMouseInputEnabled(true)
	self.clip:SetMouseInputEnabled(true)
	self.content = PP.Sources.Build(self.src, self.clip)
	windowPanel:SetMouseInputEnabled(winMouse)
	self.clip:SetContent(self.content)
	if not self.content then
		local err = self.clip:Add("PinnedPanelsError")
		err:Dock(FILL)
		err:SetMouseInputEnabled(true)
		err:SetRetry(function() self:MarkForRebuild() end)
		return
	end
	-- Collapse memory: GMod's own cookie per category, saved on every toggle. Not for another addon's
	-- embedded panel: we only change what we can put back.
	if PP.Src.Is(self.src, "adopt") then return end
	for _, cat in ipairs(categories(self.content, {}, 0)) do
		local label = categoryLabel(cat)
		if label then cat:SetCookieName("pinnedpanels." .. self.src .. "." .. label) end
	end
	if self.filter:GetValue() ~= "" then self:ApplyFilter() end
end

-- Hands the content back before the host clears or loses it: the filter puts hidden rows back, and an
-- embedded panel returns to Embed instead of being removed with us.
function HOST:Unbuild()
	if not IsValid(self.content) then return end
	if self.filter:GetValue() ~= "" then unfilter(self.content, 0) end
	PP.Sources.Unbuild(self.src, self.content)
end

-- "Rebuild content": a tool that rebuilt its spawn-menu panel doesn't update pinned copies.
function HOST:MarkForRebuild()
	self.built = false
	self.nextRestrict = nil
end

-- A language change: control panels (tools, post-process) are built again so they follow the game
-- language like the spawn menu's own copies; other tabs keep what they show (they hold browsing or
-- editing state) unless they failed.
local CONTROL_PANELS = { tool = true, postprocess = true, active = true, quick = true }
function HOST:Relocalize()
	self.filter:SetPlaceholderText(PP.L("filter.controls"))
	self.restrictText, self.nextRestrict = nil, nil
	if self.built and (CONTROL_PANELS[PP.Src.Kind(self.src)] or not self.content) then self:MarkForRebuild() end
end

function HOST:SetCrop(crop)
	self.clip:SetCrop(crop)
end

function HOST:SetFilterBar(on)
	if self.filter:IsVisible() == on then return end
	self.filter:SetVisible(on)
	if not on and self.filter:GetValue() ~= "" then
		self.filter:SetText("")
		self:ApplyFilter()
	end
	self:InvalidateLayout()
end

function HOST:ApplyFilter()
	if IsValid(self.content) then filterContent(self.content, self.filter:GetValue()) end
end

-- The content's natural width (control panels only) and height, and the panel they were measured
-- against, so the window can add its own chrome. nil when there is nothing to measure.
function HOST:NaturalSize()
	local content = self.content
	if not IsValid(content) then return nil end
	local scroll, canvas = findCanvas(content)
	local ref = scroll or content
	if scroll then
		scroll:InvalidateLayout(true)
		canvas:InvalidateLayout(true)
	else
		content:InvalidateLayout(true)
	end
	local w
	if CONTROL_PANELS[PP.Src.Kind(self.src)] then
		local natural = naturalWidth(canvas or content, 0)
		if natural > 60 then w = natural end
	end
	local h = bottomExtent(canvas or content)
	if h <= 0 then return nil end
	return w, h, ref
end

vgui.Register("PinnedPanelsTabHost", HOST, "Panel")
