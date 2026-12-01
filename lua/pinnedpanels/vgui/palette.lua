-- PinnedPanelsPalette: a searchable launcher for actions, pinned windows (including a way
-- back from click-through), tools and content tabs. Categories sort by id, not by their translated
-- names. It holds the "palette" cursor reason while open.

local PP = PinnedPanels
local Icons = PP.Icons
local Layout, Sources, Desktop, Input, Util, T = PP.Layout, PP.Sources, PP.Desktop, PP.Input, PP.Util, PP.Theme

PP.Palette = PP.Palette or {}

-- Design pixels, drawn through S (the palette is made again each time it opens).
local S = T.S
local W, H, HEADER_H, FOOTER_H, ROW_H = 580, 470, 48, 24, 44
local MAX_ROWS = 80
local CATEGORIES = {
	action = { 1, "cat.action" },
	pinned = { 2, "cat.pinned" },
	tool = { 3, "cat.tool" },
	content = { 4, "cat.content" },
	native = { 5, "cat.native" },
}

-- Everything the palette can run, collected when it opens.
local function collect()
	local list = {}
	local function add(cat, text, sub, icon, run)
		list[#list + 1] = {
			cat = cat,
			order = CATEGORIES[cat][1],
			catText = PP.L(CATEGORIES[cat][2]),
			text = text
				or "",
			sub = sub,
			icon = icon,
			run = run
		}
	end

	for _, def in ipairs(PP.Actions.list) do
		if def.palette and (not def.visible or def.visible()) then
			add("action", PP.Actions.Name(def), def.sub and PP.L(def.sub), def.icon,
				function() PP.Actions.Run(def.id) end)
		end
	end
	for _, record in ipairs(Layout.Windows()) do
		if #record.tabs > 0 and not Desktop.IsDormant(record) then
			local id, title = record.id, Layout.Title(record)
			add("pinned", title, PP.L("sub.show_front"), Icons.window, function()
				Desktop.RestoreAndFront(id)
				Input.SetCursorMode(true)
			end)
		end
	end
	for _, sourceEntry in ipairs(Sources.tools) do
		add("tool", Sources.Title(sourceEntry.key), sourceEntry.category, Icons.tool,
			function() Desktop.PinSource(sourceEntry.key) end)
	end
	for _, sourceEntry in ipairs(Sources.creations) do
		add("content", Sources.Title(sourceEntry.key), PP.L("sub.content_browser"), sourceEntry.icon
			or Icons.content,
			function() Desktop.PinSource(sourceEntry.key) end)
	end
	for _, sourceEntry in ipairs(Sources.natives) do
		add("native", Sources.Title(sourceEntry.key), sourceEntry.category, Icons.widget,
			function() Desktop.PinSource(sourceEntry.key) end)
	end
	return list
end

-- Best matches first (the subtitle counts, less than the name), then category, then name.
local function filter(entries, query)
	query = string.Trim(query:lower())
	local scored = {}
	for _, paletteItem in ipairs(entries) do
		local score = 0
		if query ~= "" then
			score = Util.Fuzzy(paletteItem.text, query)
			local subScore = paletteItem.sub and Util.Fuzzy(paletteItem.sub, query)
			if subScore and (not score or subScore + 200 < score) then score = subScore + 200 end
		end
		if score then scored[#scored + 1] = { item = paletteItem, score = score } end
	end
	table.sort(scored, function(a, b)
		if a.score ~= b.score then return a.score < b.score end
		if a.item.order ~= b.item.order then return a.item.order < b.item.order end
		return a.item.text:lower() < b.item.text:lower()
	end)
	local matches = {}
	for i = 1, math.min(#scored, MAX_ROWS) do matches[i] = scored[i].item end
	return matches, #scored
end

-- ── Rows ────────────────────────────────────────────────────

local ROW = {}

function ROW:Init()
	self:SetText("")
	self:SetTall(S(ROW_H))
end

function ROW:Setup(palette, index, entry)
	self.palette, self.index, self.entry = palette, index, entry
	self.mat = entry.icon and T.Icon(entry.icon)
end

function ROW:DoClick()
	self.palette:Run(self.entry)
end

-- The mouse only takes the selection once it actually moves, so scrolling by keyboard under a resting
-- cursor doesn't steal it.
function ROW:OnCursorEntered()
	local p = self.palette
	local mx, my = input.GetCursorPos()
	if p.guardX == mx and p.guardY == my then return end
	p.guardX, p.guardY = nil, nil
	p.sel = self.index
end

function ROW:Paint(w, h)
	local paletteItem, selected = self.entry, self.palette.sel == self.index
	if selected then
		draw.RoundedBox(S(5), 0, 0, w, h, T.paletteSelected)
		surface.SetDrawColor(T.accent)
		surface.DrawRect(0, S(4), S(3), h - S(8))
	elseif self:IsHovered() then
		draw.RoundedBox(S(5), 0, 0, w, h, T.hover)
	end
	local x = S(14)
	if self.mat then
		local icon = S(16)
		surface.SetMaterial(self.mat)
		surface.SetDrawColor(255, 255, 255, 255)
		surface.DrawTexturedRect(x, math.floor((h - icon) / 2), icon, icon)
		x = S(40)
	end
	local main = selected and T.textBright or T.text
	-- The name and its subtitle stop short of the category word on the right.
	surface.SetFont(T.FONT_PALETTE_SUB)
	local room = w - S(24) - surface.GetTextSize(paletteItem.catText) - x
	local text = T.Fit(paletteItem.text, T.FONT_PALETTE_ITEM, room)
	if paletteItem.sub and paletteItem.sub ~= "" then
		draw.SimpleText(text, T.FONT_PALETTE_ITEM, x, S(7), main, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		draw.SimpleText(T.Fit(paletteItem.sub, T.FONT_PALETTE_SUB, room), T.FONT_PALETTE_SUB, x, h - S(7), selected
			and T.text or T.textMuted, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
	else
		draw.SimpleText(text, T.FONT_PALETTE_ITEM, x, h / 2, main, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end
	draw.SimpleText(paletteItem.catText, T.FONT_PALETTE_SUB, w - S(12), h / 2, selected and T.text or T.textSubtle,
		TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
end

vgui.Register("PinnedPanelsPaletteRow", ROW, "DButton")

-- ── The palette ─────────────────────────────────────────────

local PALETTE = {}

function PALETTE:Init()
	local w, h, header, footer = S(W), S(H), S(HEADER_H), S(FOOTER_H)
	self:SetSize(math.min(w, ScrW()), math.min(h, ScrH()))
	w, h = self:GetSize()
	self:Center()
	self.entries = collect()
	self.rows = {}
	self.sel = 1
	self.navText = PP.L("palette.nav")

	self.search = self:Add("DTextEntry")
	self.search:SetPos(S(16), S(10))
	self.search:SetSize(w - S(32), S(28))
	self.search:SetFont(T.FONT_PALETTE_QUERY)
	self.search:SetPlaceholderText(PP.L("palette.search"))
	self.search:SetUpdateOnType(true)
	self.search:SetPaintBackground(false)
	self.search:SetTextColor(T.textBright)
	self.search:SetCursorColor(T.textBright)
	self.search.OnValueChange = function() self:Rebuild() end
	self.search.OnKeyCodeTyped = function(_, code) return self:Key(code) end

	self.list = self:Add("DScrollPanel")
	self.list:SetPos(S(8), header + S(4))
	self.list:SetSize(w - S(16), h - header - footer - S(8))
	self:Rebuild()
end

function PALETTE:Rebuild()
	self.list:Clear()
	self.rows, self.sel = {}, 1
	self.list:GetVBar():SetScroll(0)
	self.guardX, self.guardY = input.GetCursorPos()

	local shown, total = filter(self.entries, self.search:GetValue())
	self.countText = #shown >= total and PP.LN("palette.results", #shown) or PP.L("palette.results_of", #shown, total)
	if #shown == 0 then
		local empty = self.list:Add("DLabel")
		empty:Dock(TOP)
		empty:DockMargin(S(12), S(14), S(12), 0)
		empty:SetFont(T.FONT_PALETTE_ITEM)
		empty:SetContentAlignment(5)
		empty:SetTextColor(T.textMuted)
		empty:SetText(PP.L("palette.no_matches"))
		return
	end
	for i, paletteItem in ipairs(shown) do
		local row = self.list:Add("PinnedPanelsPaletteRow")
		row:Dock(TOP)
		row:DockMargin(S(4), S(2), S(4), 0)
		row:Setup(self, i, paletteItem)
		self.rows[i] = row
	end
end

-- Keeps the selected row in view after keyboard moves.
function PALETTE:Select(index)
	if #self.rows == 0 then return end
	self.sel = math.Clamp(index, 1, #self.rows)
	self.guardX, self.guardY = input.GetCursorPos()
	local row = self.rows[self.sel]
	self.list:InvalidateLayout(true)
	local _, y = row:GetPos()
	local bar, view, margin = self.list:GetVBar(), self.list:GetTall(), S(4)
	if y - margin < bar:GetScroll() then
		bar:SetScroll(y - margin)
	elseif y + row:GetTall() + margin > bar:GetScroll() + view then
		bar:SetScroll(y + row:GetTall() + margin - view)
	end
end

function PALETTE:Key(code)
	local n = #self.rows
	if code == KEY_ESCAPE then
		self:Remove()
	elseif code == KEY_ENTER or code == KEY_PAD_ENTER then
		local row = self.rows[self.sel]
		if row then self:Run(row.entry) end
	elseif code == KEY_DOWN or code == KEY_TAB then
		if n > 0 then self:Select(self.sel % n + 1) end
	elseif code == KEY_UP then
		if n > 0 then self:Select((self.sel - 2) % n + 1) end
	elseif code == KEY_PAGEDOWN then
		self:Select(self.sel + 8)
	elseif code == KEY_PAGEUP then
		self:Select(self.sel - 8)
	else
		return
	end
	return true
end

-- Other addons' code can run from here (a content tab's builder); errors are printed, the palette closes.
function PALETTE:Run(entry)
	self:Remove()
	local ok, err = xpcall(entry.run, debug.traceback)
	if not ok then ErrorNoHalt("[Pinned Panels] palette: " .. tostring(err) .. "\n") end
end

function PALETTE:OnRemove()
	Input.Cursor("palette", false)
	if PP.Palette.panel == self then PP.Palette.panel = nil end
end

function PALETTE:Paint(w, h)
	local radius, header, footer = S(8), S(HEADER_H), S(FOOTER_H)
	draw.RoundedBox(radius, 0, 0, w, h, T.popupBg)
	draw.RoundedBoxEx(radius, 0, 0, w, header, T.popupHeader, true, true, false, false)
	surface.SetDrawColor(T.accent)
	surface.DrawRect(0, header - 1, w, 1)
	draw.RoundedBoxEx(radius, 0, h - footer, w, footer, T.paletteFooter, false, false, true, true)
	draw.SimpleText(self.navText, T.FONT_PALETTE_SUB, S(14), h - footer / 2, T.textMuted, TEXT_ALIGN_LEFT,
		TEXT_ALIGN_CENTER)
	draw.SimpleText(self.countText, T.FONT_PALETTE_SUB, w - S(14), h - footer / 2, T.textSubtle, TEXT_ALIGN_RIGHT,
		TEXT_ALIGN_CENTER)
	surface.SetDrawColor(T.inputBorder)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
end

vgui.Register("PinnedPanelsPalette", PALETTE, "EditablePanel")

-- A click anywhere else closes it, as a menu would.
hook.Add("VGUIMousePressed", "PinnedPanels.Palette", function(panel)
	local palette = PP.Palette.panel
	if IsValid(palette) and panel ~= palette and not panel:HasParent(palette) then palette:Remove() end
end)

-- Opens the palette, or closes it if it's open.
function PP.Palette.Toggle()
	if IsValid(PP.Palette.panel) then
		PP.Palette.panel:Remove()
		return
	end
	Input.Cursor("palette", true)
	local p = vgui.Create("PinnedPanelsPalette")
	p:MakePopup()
	p.search:RequestFocus()
	PP.Palette.panel = p
end
