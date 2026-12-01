-- How an embedded window, or a part of one, keeps working away from where its owner put it: our tab
-- stands in for the window its children call into, a part's owner places the placeholder instead of
-- the part, and the window says it is visible while its part is being drawn in our tab. Used by
-- embed.lua, which moves the panels.

local PP = PinnedPanels
PP.Embed = PP.Embed or {}
local Embed = PP.Embed
local META = FindMetaTable("Panel")

-- ── Standing in for the window ──────────────────────────────
-- A window's contents call into it through GetParent(): a tab button tells its frame which tab is
-- active, a close button closes it. Their parent is our box now, so the box answers for the window:
-- every Lua method the window has and a plain panel hasn't is passed on to it, and what they read
-- from their parent is read from the window. What the engine itself calls on a panel is left out, or
-- the window would think, lay out and paint twice.
local ENGINE = {
	Init = true,
	Paint = true,
	PaintOver = true,
	Think = true,
	PerformLayout = true,
	AnimationThink = true,
	ApplySchemeSettings = true,
	OnRemove = true,
	OnDeletion = true,
	OnChildAdded = true,
	OnChildRemoved = true,
	OnSizeChanged = true,
	OnScreenSizeChanged = true,
	OnMousePressed = true,
	OnMouseReleased = true,
	OnMouseWheeled = true,
	OnCursorMoved = true,
	OnCursorEntered = true,
	OnCursorExited = true,
	OnKeyCodePressed = true,
	OnKeyCodeReleased = true,
	OnFocusChanged = true,
	OnTextChanged = true,
	TestHover = true,
	ActionSignal = true,
	DragHoverClick = true,
	DragHoverEnd = true,
	DroppedOn = true,
	LoadCookies = true,
	PreAutoRefresh = true,
	PostAutoRefresh = true,
	GenerateExample = true,
	PaintManual = true,
	DoModal = true,
	-- Nor what says which panel this is, or how the engine left it.
	ClassName = true,
	Base = true,
	BaseClass = true,
	ThisClass = true,
	Hovered = true,
	Depressed = true,
	Dragging = true,
}

local function forwardMethodsTo(inner, shell)
	local t = inner:GetTable()
	local function forward(name)
		return function(_, ...)
			if not IsValid(shell) then return end
			local fn = shell[name]
			if isfunction(fn) then return fn(shell, ...) end
		end
	end
	for name, v in pairs(shell:GetTable()) do
		if isstring(name) and isfunction(v) and not ENGINE[name] and inner[name] == nil then t[name] = forward(name) end
	end
	-- Anything else it is asked for: the window's value, as it is at that moment.
	setmetatable(t, {
		__index = function(_, name)
			if ENGINE[name] or not IsValid(shell) then return nil end
			local v = shell:GetTable()[name]
			if isfunction(v) then
				v = forward(name)
				rawset(t, name, v)
			end
			return v
		end
	})
end
Embed.ForwardMethodsTo = forwardMethodsTo

-- A part is still its owner's to show, hide, place and size: a tab sheet hides the page it leaves and
-- lays out the one it shows, a list re-docks its rows. Left alone, that reaches the part in our window
-- (a pinned page went blank the moment another tab was chosen). So while a part is pinned, what its
-- owner says to it about its place goes to the placeholder, which is what stands in that place; the
-- part stays shown and filling its tab. The engine's own functions are kept to act on the part itself.
-- StretchToParent is among them because it doesn't go through SetPos: it assigns the panel's x and y,
-- which moves it at once. The spawn menu's divider lays its right side out that way every time the menu
-- opens, and the pinned tool menu went a screen to the right inside its window, which showed empty.
local PLACE = { "SetVisible", "SetPos", "SetX", "SetY", "SetSize", "SetWide", "SetTall", "SetWidth", "SetHeight",
	"StretchToParent", "Dock", "DockMargin", "SetZPos" }

-- What its owner asks a part about its place is answered by the placeholder too. A sheet's strip of
-- tabs lays the tabs out by each one's width: a tab pinned and made 460 wide in our window pushed its
-- neighbours 460 along the strip, in the real menu. The part's own code has to get the truth,
-- though, to lay itself out in the window it is in. The two are told apart by who asks: the first
-- local of the calling function is its "self" (or the panel it was handed); the part or something
-- inside it gets the part's own answer, any other panel the placeholder's. A caller that can't be
-- told (no panel there) gets the part's own, as before.
local READ = { "GetWide", "GetTall", "GetSize", "GetPos", "GetX", "GetY", "GetBounds", "IsVisible", "GetDock",
	"GetDockMargin", "GetZPos" }

-- The part's own code sizing or moving the part (a tab that fits itself to its text, a control that
-- sets its width to the width it has) has nothing to say while it is pinned: here it fills its tab, and
-- the place it left isn't its own to size (it copied its 490 pixels in our window onto its
-- placeholder). So that is dropped. What it says about showing, docking and order still goes to the
-- placeholder, as everyone's does.
local OWN_DROPPED = {
	SetPos = true,
	SetX = true,
	SetY = true,
	SetSize = true,
	SetWide = true,
	SetTall = true,
	SetWidth = true,
	SetHeight = true,
	StretchToParent = true
}

local function redirectPlacementToPlaceholder(embedEntry)
	local target, placeholder = embedEntry.target, embedEntry.placeholder
	local t = target:GetTable()
	-- Whether the panel that calls (two levels up from here) is the part or inside it.
	local function own(who)
		return ispanel(who) and IsValid(who) and (who == target or who:HasParent(target))
	end
	-- The placeholder stands in for the part (standIn): asked for something it hasn't, it passes the
	-- part's on. These it has to answer for itself, or it would give the part's place for its own.
	local pt = placeholder:GetTable()
	for _, names in ipairs({ PLACE, READ }) do
		for _, name in ipairs(names) do
			if META[name] then pt[name] = META[name] end
		end
	end
	embedEntry.shielded = {}
	for _, name in ipairs(PLACE) do
		embedEntry.shielded[name] = rawget(t, name) or false
		local dropped = OWN_DROPPED[name]
		t[name] = function(_, ...)
			if dropped then
				local _, who = debug.getlocal(2, 1)
				if own(who) then return end
			end
			if IsValid(placeholder) then return META[name](placeholder, ...) end
		end
	end
	for _, name in ipairs(READ) do
		local real = META[name]
		if real then
			embedEntry.shielded[name] = rawget(t, name) or false
			t[name] = function(self, ...)
				local _, who = debug.getlocal(2, 1)
				-- Nor what the part is in now (our tab and window), which asks about it as it is.
				if ispanel(who) and who ~= target and IsValid(who) and IsValid(placeholder)
					and not who:HasParent(target) and not target:HasParent(who) then
					return real(placeholder, ...)
				end
				return real(self, ...)
			end
		end
	end
end

local function undoPlacementRedirect(embedEntry)
	if not embedEntry.shielded or not IsValid(embedEntry.target) then return end
	local t = embedEntry.target:GetTable()
	for name, was in pairs(embedEntry.shielded) do t[name] = was or nil end
	embedEntry.shielded = nil
end

-- A part's controls can ask whether the window they came from is open before they draw: Magic Align
-- blanks its row in the tool list and writes the name itself, but only "while the spawn menu is
-- visible", so in a pinned tool menu the row was empty until Q was held. The part is on screen
-- in our window, so while it is being drawn there its window answers that it is visible. Only then:
-- everything else, the menu's own code included, gets the truth. Several parts can share a window.
local visibilityOverrides = setmetatable({}, { __mode = "k" }) -- shell -> { n, was }

local function overrideShellVisibility(embedEntry)
	local shell = embedEntry.shell
	if not IsValid(shell) then return end
	local entry = visibilityOverrides[shell]
	if not entry then
		local t = shell:GetTable()
		entry = { n = 0, was = rawget(t, "IsVisible") or false }
		visibilityOverrides[shell] = entry
		t.IsVisible = function(self)
			local p = Embed.painting
			if p and p.shell == self then return true end
			return META.IsVisible(self)
		end
	end
	entry.n = entry.n + 1
	embedEntry.seen = shell
end

local function unseenShell(embedEntry)
	local shell, entry = embedEntry.seen, embedEntry.seen and visibilityOverrides[embedEntry.seen]
	embedEntry.seen = nil
	if not entry then return end
	entry.n = entry.n - 1
	if entry.n > 0 then return end
	visibilityOverrides[shell] = nil
	if IsValid(shell) then shell:GetTable().IsVisible = entry.was or nil end
end

-- Says where the part went, in the place it left (its sheet still has a tab for it).
-- Kept inside the place: a spawn icon's is 128 wide, and the sentence ran over its neighbours.
-- Not while the pinned window lies over the middle of the place, where the words go: the spawn menu is
-- drawn over our windows, so the note was written across the very thing it says is elsewhere.
local function paintPlaceholder(self, w, h)
	local box = self.ppEntry and self.ppEntry.box
	if IsValid(box) then
		local shown, p = true, box
		while IsValid(p) do
			if not p:IsVisible() then
				shown = false
				break
			end
			p = p:GetParent()
		end
		if shown and PP.Util.Contains(box, self:LocalToScreen(w / 2, h / 2)) then return end
	end
	PP.Theme.Note(w, h, PP.L("embed.elsewhere"), PP.L("embed.elsewhere_short"))
end

Embed.RedirectPlacement = redirectPlacementToPlaceholder
Embed.UndoPlacementRedirect = undoPlacementRedirect
Embed.OverrideShellVisibility = overrideShellVisibility
Embed.RestoreShellVisibility = unseenShell
Embed.PaintPlaceholder = paintPlaceholder
