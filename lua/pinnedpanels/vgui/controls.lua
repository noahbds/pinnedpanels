-- Small shared controls painted from theme tokens: PinnedPanelsButton, PinnedPanelsSearch, PinnedPanelsError.
-- They draw at the UI scale; the sizes their users give them are screen pixels (T.S of a design size).

local PP = PinnedPanels
local T = PP.Theme
local S = T.S

-- ── PinnedPanelsButton ──────────────────────────────────────
-- SetOn(true) gives the green "pinned" look; SetDanger(true) the red one. SetIcon takes an icon16 path.

local BUTTON = {}

function BUTTON:Init()
	self:SetText("")
	self.label = ""
	self.on = false
end

-- The width a button is given is the least it has: it grows to hold its label, which is longer in
-- other languages than in the one the width was chosen for (a third longer in French or German). A
-- button whose width is someone else's to give (docked to fill) cuts its label instead.
local META = FindMetaTable("Panel")
local ICON, ICON_W, PAD_W = 16, 20, 14

function BUTTON:Needed()
	surface.SetFont(T.FONT_DEFAULT)
	local text = self.label ~= "" and surface.GetTextSize(self.label) or 0
	return text + (self.icon and S(ICON_W) or 0) + S(PAD_W)
end

function BUTTON:FitWidth()
	if self.leastWide then META.SetWide(self, math.max(self.leastWide, self:Needed())) end
end

function BUTTON:SetWide(w)
	self.leastWide = w
	self:FitWidth()
end

function BUTTON:SetLabel(text)
	self.label = text
	self:FitWidth()
end

function BUTTON:SetOn(on) self.on = on end

function BUTTON:SetDanger(on) self.danger = on end

function BUTTON:SetIcon(path)
	self.icon = path and PP.Theme.Icon(path)
	self:FitWidth()
end

local DISABLED_ALPHA = 90

function BUTTON:Paint(w, h)
	local enabled = self:IsEnabled()
	local hovered = enabled and self:IsHovered()
	-- A disabled button is drawn faded, so it doesn't look like it can be clicked.
	surface.SetAlphaMultiplier(enabled and 1 or DISABLED_ALPHA / 255)
	local bg, outline, text
	if self.on then
		bg, outline, text = hovered and T.buttonOnHover or T.buttonOn, T.buttonOnOutline, T.buttonOnText
	elseif self.danger then
		bg, outline, text = hovered and T.dangerHover or T.dangerBg, T.buttonOutline, T.dangerText
	else
		bg, outline, text = hovered and T.buttonHover or T.button, T.buttonOutline, T.buttonText
	end
	draw.RoundedBox(S(4), 0, 0, w, h, bg)
	surface.SetDrawColor(outline)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
	local x = w / 2
	local font, icon, gap = T.FONT_DEFAULT, S(ICON), S(4)
	local label = T.Fit(self.label, font, math.max(w - (self.icon and S(ICON_W) or 0) - S(6), 0))
	if self.icon then
		surface.SetFont(font)
		local tw = label ~= "" and surface.GetTextSize(label) + gap or 0
		local ix = math.floor((w - icon - tw) / 2)
		surface.SetMaterial(self.icon)
		surface.SetDrawColor(255, 255, 255, 255)
		surface.DrawTexturedRect(ix, math.floor((h - icon) / 2), icon, icon)
		x = ix + S(ICON_W) + (tw - gap) / 2
	end
	draw.SimpleText(label, font, x, h / 2, text, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	surface.SetAlphaMultiplier(1)
end

vgui.Register("PinnedPanelsButton", BUTTON, "DButton")

-- ── PinnedPanelsSearch ──────────────────────────────────────

local SEARCH = {}

function SEARCH:Init()
	self:SetFont(T.FONT_DEFAULT)
end

function SEARCH:Paint(w, h)
	draw.RoundedBox(S(4), 0, 0, w, h, T.inputBg)
	surface.SetDrawColor(T.inputBorder)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
	if self:GetText() == "" then
		draw.SimpleText(self:GetPlaceholderText() or "", T.FONT_DEFAULT, S(5), h / 2, T.textMuted, TEXT_ALIGN_LEFT,
			TEXT_ALIGN_CENTER)
	end
	self:DrawTextEntryText(T.inputText, T.inputCursor, T.inputText)
end

vgui.Register("PinnedPanelsSearch", SEARCH, "DTextEntry")

-- ── PinnedPanelsError ───────────────────────────────────────
-- Shown in a tab whose content failed to build, with a Retry button.

local ERROR = {}

function ERROR:Init()
	self.label = self:Add("DLabel")
	self.label:Dock(TOP)
	self.label:DockMargin(S(8), S(8), S(8), S(4))
	self.label:SetFont(T.FONT_DEFAULT)
	self.label:SetWrap(true)
	self.label:SetAutoStretchVertical(true)
	self.label:SetTextColor(T.danger)
	self.label:SetText(PP.L("source.error"))

	self.retry = self:Add("PinnedPanelsButton")
	self.retry:Dock(TOP)
	self.retry:DockMargin(S(8), S(4), S(8), S(8))
	self.retry:SetTall(S(24))
	self.retry:SetLabel(PP.L("btn.retry"))
end

function ERROR:SetRetry(fn)
	self.retry.DoClick = fn
end

function ERROR:Paint() end

vgui.Register("PinnedPanelsError", ERROR, "DPanel")
