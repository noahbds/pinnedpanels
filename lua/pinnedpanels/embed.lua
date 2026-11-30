-- Embed mode: another addon's panel in a pinned tab, for everything our windows do (groups, crop,
-- filter, keyboard navigation). A window's contents move into the tab and the emptied window (the shell)
-- stays alive but invisible, so its Think keeps running; the window itself is never reparented.
-- A part of a window moves alone and leaves an invisible placeholder so its owner's layout holds. Release
-- puts everything back as it was; adopted panels are only removed when their owner removed its window.

local PP = PinnedPanels
PP.Embed = PP.Embed or {}
local Embed = PP.Embed
local Layout, Desktop, Input = PP.Layout, PP.Desktop, PP.Input

local TIMER, INTERVAL = "PinnedPanels.Embed", 0.25
-- Our window's chrome around a tab's content: its edges, and its header when there is no title strip to crop.
local CHROME_W, CHROME_H, CHROME_HEADER = 10, 4, 29
local BIG, BIG_START = 0.8, 0.6 -- of the screen, each way
local CHROME = PP.Util.DFRAME_CHROME

-- src -> { mode, target, shell, box, moved = { { panel, parent, dock, margin, x, y, w, h, z } }, skip,
-- original?, placeholder?, ownerHidden? }
Embed.live = Embed.live or {}
Embed.byPanel = Embed.byPanel or {} -- adopted panel -> entry
Embed.shells = Embed.shells or {}   -- emptied window -> entry

-- A part its owner keeps taking back is let go for good: this many times within this many seconds.
local FIGHT_MAX, FIGHT_TIME = 3, 10
local fights = {} -- src -> { since, n }

-- ── PinnedPanelsEmbedBox ────────────────────────────────────
-- The tab content: holds the adopted panels while the tab exists, hidden and unparented while it doesn't.
-- An embedded window's shell is given its size, so its owner lays the contents out for the size they
-- have; if the owner then sets another, the window follows that (ownerSize).

local BOX = {}

-- Mouse input on for both: panels take their parent's state when created, and the box is made
-- before any window holds it.
function BOX:Init()
	self:SetMouseInputEnabled(true)
	self.inner = self:Add("Panel")
	self.inner:SetMouseInputEnabled(true)
	self.inner:Dock(FILL)
end

function BOX:SetOwnerHidden(ownerHidden)
	self.inner:SetVisible(not ownerHidden)
	self.notice = ownerHidden and PP.L("embed.closed") or nil
end

function BOX:PerformLayout(w, h)
	local embedEntry = Embed.live[self.src]
	if embedEntry and embedEntry.mode == "embed" and IsValid(embedEntry.shell) then embedEntry.shell:SetSize(w, h) end
end

function BOX:Paint(w, h)
	-- Until PaintOver, which comes after the children: what is being drawn is this tab's (seenShell).
	Embed.painting = Embed.live[self.src]
	if self.notice then PP.Theme.Note(w, h, self.notice, PP.L("embed.closed_short")) end
end

function BOX:PaintOver()
	Embed.painting = nil
end

vgui.Register("PinnedPanelsEmbedBox", BOX, "Panel")

-- ── Standing in for the window ──────────────────────────────
-- A window's contents call into it through GetParent(): a tab button tells its frame which tab is
-- active, a close button closes it. Their parent is our box now, so the box answers for the window:
-- every Lua method the window has and a plain panel hasn't is passed on to it, and what they read
-- from their parent is read from the window. What the engine itself calls on a panel is left out, or
-- the window would think, lay out and paint twice.
local ENGINE = {
	Init = true, Paint = true, PaintOver = true, Think = true, PerformLayout = true, AnimationThink = true, ApplySchemeSettings = true,
	OnRemove = true, OnDeletion = true, OnChildAdded = true, OnChildRemoved = true, OnSizeChanged = true, OnScreenSizeChanged = true,
	OnMousePressed = true, OnMouseReleased = true, OnMouseWheeled = true, OnCursorMoved = true, OnCursorEntered = true,
	OnCursorExited = true, OnKeyCodePressed = true, OnKeyCodeReleased = true, OnFocusChanged = true, OnTextChanged = true,
	TestHover = true, ActionSignal = true, DragHoverClick = true, DragHoverEnd = true, DroppedOn = true, LoadCookies = true,
	PreAutoRefresh = true, PostAutoRefresh = true, GenerateExample = true, PaintManual = true, DoModal = true,
	-- Nor what says which panel this is, or how the engine left it.
	ClassName = true, Base = true, BaseClass = true, ThisClass = true, Hovered = true, Depressed = true, Dragging = true,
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
	setmetatable(t, { __index = function(_, name)
		if ENGINE[name] or not IsValid(shell) then return nil end
		local v = shell:GetTable()[name]
		if isfunction(v) then
			v = forward(name)
			rawset(t, name, v)
		end
		return v
	end })
end

-- ── Moving panels ───────────────────────────────────────────

local function remember(p)
	local x, y = p:GetPos()
	return { panel = p, parent = p:GetParent(), dock = p:GetDock(), margin = { p:GetDockMargin() }, x = x, y = y, w = p:GetWide(), h = p:GetTall(), z = p:GetZPos() }
end

-- A panel given a parent takes that parent's mouse and keyboard input, whatever its own was (seen in
-- game: a button put under a panel that takes no mouse stops taking it, and doesn't get it back when
-- the parent does). An emptied window takes neither while it is pinned, so what went back into it came
-- back dead: XGUI, unpinned, could no longer be clicked. So a panel keeps its own through the move.
local function reparent(p, parent)
	local mouse, keyboard = p:IsMouseInputEnabled(), p:IsKeyboardInputEnabled()
	p:SetParent(parent)
	if p:IsMouseInputEnabled() ~= mouse then p:SetMouseInputEnabled(mouse) end
	if p:IsKeyboardInputEnabled() ~= keyboard then p:SetKeyboardInputEnabled(keyboard) end
end

local function moveIntoBox(embedEntry, p)
	embedEntry.moved[#embedEntry.moved + 1] = remember(p)
	Embed.byPanel[p] = embedEntry
	reparent(p, embedEntry.box.inner)
end

-- The shell's children, in order, from a snapshot: not its chrome, never a popup.
-- bornInShell: they were made after the window was pinned (a page its owner builds again on every tab
-- click, like the LVS menu's). Made under the shell, which takes no mouse while pinned, they were born
-- without it too (seen in game: every click in the LVS menu's "Controls" page went nowhere). They get
-- the mouse the window itself had before it was pinned.
local function adoptChildren(embedEntry, bornInShell)
	for _, c in ipairs(embedEntry.shell:GetChildren()) do
		if not embedEntry.skip[c] and not Embed.byPanel[c] and not c:IsPopup() then
			if bornInShell and embedEntry.original.mouse and not c:IsMouseInputEnabled() then c:SetMouseInputEnabled(true) end
			moveIntoBox(embedEntry, c)
		end
	end
	embedEntry.count = embedEntry.shell:ChildCount()
end

-- A panel made with the shell as its parent (its owner building a new page, as the LVS menu does on
-- every tab click) is born with the parent's mouse input, and so is everything made under it while it
-- is still there. The shell takes no mouse while it is pinned, so the whole page would be born unable
-- to take a click. For the length of the call the shell has the mouse it had before it was pinned.
-- (Called by the vgui.Create wrapper in trace.lua. Should the call error, Embed.Frame hides the shell
-- again on the next frame.)
function Embed.CreateInShell(shell, create, ...)
	local embedEntry = Embed.shells[shell]
	local lend = embedEntry and embedEntry.original and embedEntry.original.mouse and not shell:IsMouseInputEnabled()
	if lend then shell:SetMouseInputEnabled(true) end
	local panel = create(...)
	if lend and IsValid(shell) then shell:SetMouseInputEnabled(false) end
	return panel
end

-- The shell: no input, invisible, still visible to the engine so it keeps thinking.
local function hideShell(embedEntry)
	local shell = embedEntry.shell
	shell:SetMouseInputEnabled(false)
	shell:SetKeyboardInputEnabled(false)
	shell:SetAlpha(0)
end

-- An overlay window comes with a backdrop: a bare full-screen popup, painted by the same file, that
-- dims the screen and closes the window when clicked. Left as it is, it would dim the tab its window
-- is in and take every click meant for it. It is ghosted with its window and comes back with it; its
-- owner removes it when the window goes.
local function backdropOf(shell)
	local from = isfunction(shell.Paint) and PP.Recipes.FileOf(shell.Paint)
	if not from then return nil end
	for _, p in ipairs(vgui.GetWorldPanel():GetChildren()) do
		if p ~= shell and p:IsVisible() and p:IsPopup() and p:ChildCount() == 0 and isfunction(p.Paint) and PP.Recipes.FileOf(p.Paint) == from
			and PP.Recipes.Refusal(p, p) == "refuse.scene" then
			return { panel = p, alpha = p:GetAlpha(), mouse = p:IsMouseInputEnabled(), keyboard = p:IsKeyboardInputEnabled() }
		end
	end
end

local function hideBackdrop(b)
	local p = b.panel
	p:SetMouseInputEnabled(false)
	p:SetKeyboardInputEnabled(false)
	p:SetAlpha(0)
end

local function startWatching()
	-- Through the table, so a reload of this file is what runs from then on.
	if not timer.Exists(TIMER) then timer.Create(TIMER, INTERVAL, 0, function() Embed.Check() end) end
	Input.EachFrame("embed", function() Embed.Frame() end)
end


-- The window whose part this is: the panel just below a root (the world panel, or the HUD's).
local windowOf = PP.Util.TopOf

local giveKeyboard

-- A part is still its owner's to show, hide, place and size: a tab sheet hides the page it leaves and
-- lays out the one it shows, a list re-docks its rows. Left alone, that reaches the part in our window
-- (a pinned page went blank the moment another tab was chosen). So while a part is pinned, what its
-- owner says to it about its place goes to the placeholder, which is what stands in that place; the
-- part stays shown and filling its tab. The engine's own functions are kept to act on the part itself.
local META = FindMetaTable("Panel")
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
local READ = { "GetWide", "GetTall", "GetSize", "GetPos", "GetX", "GetY", "GetBounds", "IsVisible", "GetDock", "GetDockMargin", "GetZPos" }

-- The part's own code sizing or moving the part (a tab that fits itself to its text, a control that
-- sets its width to the width it has) has nothing to say while it is pinned: here it fills its tab, and
-- the place it left isn't its own to size (it copied its 490 pixels in our window onto its
-- placeholder). So that is dropped. What it says about showing, docking and order still goes to the
-- placeholder, as everyone's does.
local OWN_DROPPED = { SetPos = true, SetX = true, SetY = true, SetSize = true, SetWide = true, SetTall = true, SetWidth = true,
	SetHeight = true, StretchToParent = true }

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
				if ispanel(who) and who ~= target and IsValid(who) and IsValid(placeholder) and not who:HasParent(target) and not target:HasParent(who) then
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

-- Moves target into tab src: a window's contents (mode "embed") or the one panel (mode "part").
function Embed.Attach(src, target, mode)
	-- A pinned window that was given the keyboard gives it back first: the window being emptied loses
	-- it, and the engine would hand it to that one and raise it.
	giveKeyboard(nil)
	local embedEntry = { mode = mode, target = target, moved = {}, skip = {} }
	embedEntry.box = vgui.Create("PinnedPanelsEmbedBox")
	embedEntry.box.src = src
	embedEntry.box:SetVisible(false)
	Embed.live[src] = embedEntry
	if mode == "part" then
		embedEntry.shell = windowOf(target)
		local placeholder = vgui.Create("Panel", target:GetParent())
		placeholder:SetMouseInputEnabled(false)
		placeholder:SetPos(target:GetPos())
		placeholder:SetSize(target:GetSize())
		placeholder:Dock(target:GetDock())
		placeholder:DockMargin(target:GetDockMargin())
		placeholder:SetZPos(target:GetZPos())
		placeholder:MoveToBefore(target)
		-- The placeholder answers for the part where it was: an owner that goes through its children and
		-- calls them (a tool list clearing every category's selected row) still reaches the part.
		forwardMethodsTo(placeholder, target)
		placeholder.ppPlaceholder = true
		placeholder.ppEntry = embedEntry
		placeholder.Paint = paintPlaceholder
		placeholder:SetVisible(target:IsVisible())
		embedEntry.placeholder = placeholder
		moveIntoBox(embedEntry, target)
		-- Filling its tab, without the margins it had in its owner's layout (the spawn menu keeps its
		-- inside a hundred pixels from every edge), and shown even if it was a page its sheet had hidden.
		target:Dock(FILL)
		target:DockMargin(0, 0, 0, 0)
		target:SetVisible(true)
		redirectPlacementToPlaceholder(embedEntry)
		overrideShellVisibility(embedEntry)
	else
		local shell = target
		embedEntry.shell = shell
		embedEntry.original = { alpha = shell:GetAlpha(), mouse = shell:IsMouseInputEnabled(), keyboard = shell:IsKeyboardInputEnabled() }
		embedEntry.original.w, embedEntry.original.h = shell:GetSize()
		embedEntry.original.x, embedEntry.original.y = shell:GetPos()
		for _, k in ipairs(CHROME) do
			if IsValid(shell[k]) then embedEntry.skip[shell[k]] = true end
		end
		embedEntry.box:SetSize(shell:GetSize())
		embedEntry.box.inner:DockPadding(shell:GetDockPadding())
		Embed.shells[shell] = embedEntry
		forwardMethodsTo(embedEntry.box.inner, shell)
		adoptChildren(embedEntry)
		hideShell(embedEntry)
		embedEntry.backdrop = backdropOf(shell)
		if embedEntry.backdrop then hideBackdrop(embedEntry.backdrop) end
		Embed.MatchColours(src)
	end
	startWatching()
	hook.Run("PinnedPanelsAdoptChanged")
end

-- How much of a window's top is only its title strip, which our own header replaces: a DFrame's top
-- padding, but no further down than the first thing its owner put there (header buttons stay).
function Embed.Strip(shell)
	if not IsValid(shell.lblTitle) then return 0 end
	local _, top = shell:GetDockPadding()
	local chrome = {}
	for _, k in ipairs(CHROME) do
		if IsValid(shell[k]) then chrome[shell[k]] = true end
	end
	for _, c in ipairs(shell:GetChildren()) do
		if not chrome[c] and c:IsVisible() and not c:IsPopup() then
			local _, y = c:GetPos()
			top = math.min(top, math.max(y, 0))
		end
	end
	return top
end

-- A new pinned window for target, where it is on screen. A window's title strip is cropped away, so its
-- contents keep the positions their owner gave them. Returns the window id. waiting: the window
-- is only made; the panel is taken when it is caught.
function Embed.Take(target, adoptRec, waiting)
	local x, y = target:LocalToScreen(0, 0)
	local w, h = target:GetSize()
	-- A part that fills the screen where it is (the whole inside of the spawn menu) would cover the game
	-- for good once pinned: it starts at a size that leaves room, and can be made larger.
	if adoptRec.mode == "part" and w > ScrW() * BIG and h > ScrH() * BIG then
		local nw, nh = math.Round(ScrW() * BIG_START), math.Round(ScrH() * BIG_START)
		x, y, w, h = x + (w - nw) / 2, y + (h - nh) / 2, nw, nh
	end
	local strip = adoptRec.mode == "embed" and Embed.Strip(target) or 0
	local id, src = Layout.PinAdopted(adoptRec, x - CHROME_W / 2, y - CHROME_H, w + CHROME_W, h - strip + CHROME_HEADER + CHROME_H)
	if strip > 0 then Layout.SetCrop(id, 1, { l = 0, t = strip, r = 0, b = 0 }) end
	if not waiting then
		PP.Recipes.TakeClicker(adoptRec.signature)
		Embed.Attach(src, target, adoptRec.mode)
	end
	Embed.KeepInFront(id)
	return id
end

-- Brings the window that just took a panel to the front, and keeps it there for a few frames: a
-- window that loses the keyboard by being emptied hands it back to whichever had it before, and the
-- engine raises that one over ours right after.
local FRONT_FRAMES = 4
local fronting = {} -- window id -> frames left

function Embed.KeepInFront(id)
	Desktop.Front(id)
	fronting[id] = FRONT_FRAMES
end

-- Gives everything back: children to their parents with their layout, in their order; the part to its
-- placeholder's place; the shell its size, alpha and input. If the owner removed its window, or the place
-- the part was in, the adopted panels go too. A panel its owner already took back is left where the
-- owner put it. close: the player unpinned it, so a window is then closed as its own close button
-- would instead of coming back on screen; one without a Close is hidden if it is a popup.
function Embed.Release(src, close)
	local embedEntry = Embed.live[src]
	if not embedEntry then return end
	Embed.live[src] = nil
	if not next(Embed.live) then
		timer.Remove(TIMER)
		Input.EachFrame("embed", nil)
	end
	undoPlacementRedirect(embedEntry)
	unseenShell(embedEntry)
	for _, m in ipairs(embedEntry.moved) do
		local p, parent = m.panel, m.parent
		Embed.byPanel[p] = nil
		if IsValid(p) and not p:IsMarkedForDeletion() and p:GetParent() == embedEntry.box.inner then
			if not embedEntry.orphaned and IsValid(parent) and not parent:IsMarkedForDeletion() and IsValid(embedEntry.shell) and not embedEntry.shell:IsMarkedForDeletion() then
				reparent(p, parent)
				local placeholder = embedEntry.placeholder
				if IsValid(placeholder) then
					-- A part goes back as its owner has its place now, which the placeholder kept.
					p:MoveToBefore(placeholder)
					p:Dock(placeholder:GetDock())
					p:DockMargin(placeholder:GetDockMargin())
					p:SetPos(placeholder:GetPos())
					p:SetSize(placeholder:GetSize())
					p:SetZPos(placeholder:GetZPos())
					p:SetVisible(placeholder:IsVisible())
				else
					p:Dock(m.dock)
					p:DockMargin(m.margin[1], m.margin[2], m.margin[3], m.margin[4])
					p:SetPos(m.x, m.y)
					p:SetSize(m.w, m.h)
					p:SetZPos(m.z)
				end
			else
				p:Remove()
			end
		end
	end
	-- What held the part lays itself out again, now that the part is back in it (a strip of tabs is
	-- only laid out when something tells it to).
	if IsValid(embedEntry.placeholder) then
		local up = embedEntry.placeholder:GetParent()
		for _ = 1, 6 do
			if not IsValid(up) or up == embedEntry.shell then break end
			up:InvalidateLayout()
			up = up:GetParent()
		end
		embedEntry.placeholder:Remove()
	end
	local shell, o = embedEntry.shell, embedEntry.original
	if o then Embed.shells[shell] = nil end
	local alive = IsValid(shell) and not shell:IsMarkedForDeletion()
	if alive then PP.Recipes.Forget(shell) end
	local b = embedEntry.backdrop
	-- Unpinned, the window is closed and its owner removes the backdrop; if it only hides the window,
	-- the backdrop stays as it is, unseen, rather than dimming the screen for a window that isn't there.
	if b and alive and not close and IsValid(b.panel) and not b.panel:IsMarkedForDeletion() then
		b.panel:SetAlpha(b.alpha)
		b.panel:SetMouseInputEnabled(b.mouse)
		b.panel:SetKeyboardInputEnabled(b.keyboard)
	end
	if o and alive then
		shell:SetPos(o.x, o.y)
		shell:SetSize(o.w, o.h)
		shell:SetAlpha(o.alpha)
		shell:SetMouseInputEnabled(o.mouse)
		shell:SetKeyboardInputEnabled(o.keyboard)
		shell:InvalidateLayout(true)
		if close and shell:IsVisible() and PP.Recipes.IsWindow(shell) then
			if isfunction(shell.Close) then
				ProtectedCall(function() shell:Close() end) -- its own code: errors are contained
			elseif shell:IsPopup() then
				shell:SetVisible(false)
			end
		end
	end
	-- The window brought the cursor and is gone or closed now: the cursor goes with it.
	if embedEntry.cursor and (close or not alive) then Input.SetCursorMode(false) end
	if IsValid(embedEntry.box) then embedEntry.box:Remove() end
	hook.Run("PinnedPanelsAdoptChanged")
end

function Embed.ReleaseAll()
	for src in pairs(Embed.live) do Embed.Release(src) end
end

-- ── Tab content ─────────────────────────────────────────────

function Embed.IsLive(src)
	return Embed.live[src] ~= nil
end

-- The tab host shows the box; Unbuild takes it back before the host is cleared or removed.
function Embed.Build(src, parent)
	local embedEntry = Embed.live[src]
	if not embedEntry then return nil end
	embedEntry.box:SetParent(parent)
	embedEntry.box:SetVisible(true)
	return embedEntry.box
end

function Embed.Unbuild(src, content)
	local embedEntry = Embed.live[src]
	if not embedEntry or embedEntry.box ~= content or not IsValid(content) then return end
	content:SetVisible(false)
	content:SetParent(nil)
end

-- ── Watching ────────────────────────────────────────────────

-- The shell sits where its contents show, so what its owner places beside "its window" (menus, pickers,
-- side panels) lands beside the tab. A popup's position is in screen space whatever its parent.
local function followTab(shell, box)
	local x, y = box:LocalToScreen(0, 0)
	local parent = shell:GetParent()
	if IsValid(parent) and not shell:IsPopup() then x, y = parent:ScreenToLocal(x, y) end
	local sx, sy = shell:GetPos()
	if sx ~= x or sy ~= y then shell:SetPos(x, y) end
end

-- The owner's size wins. The tab gives the shell its size (BOX:PerformLayout); when the shell then
-- has another, its owner set it, and the window is resized by the difference so the contents get the
-- size their owner lays them out for. Acted on once per disagreement, and only when it has held for two
-- frames (a layout still on its way looks the same for one). A window that can't be given that size
-- (it wouldn't fit the screen) keeps what fits; a resize by the player is undone only if the owner
-- insists.
local function applyOwnerSize(src, embedEntry, shell, box)
	local sw, sh = shell:GetSize()
	local bw, bh = box:GetSize()
	if sw == bw and sh == bh then return end
	if embedEntry.sw ~= sw or embedEntry.sh ~= sh or embedEntry.bw ~= bw or embedEntry.bh ~= bh then
		embedEntry.sw, embedEntry.sh, embedEntry.bw, embedEntry.bh, embedEntry.sized = sw, sh, bw, bh, false
		return
	end
	if embedEntry.sized then return end
	local record = Layout.Find(src)
	local panel = record and Desktop.panels[record.id]
	if not IsValid(panel) or panel.drag or panel.resize or panel.animating or panel.editing or record.state ~= "normal" then return end
	embedEntry.sized = true
	Layout.SetGeometry(record.id, record.x, record.y, record.w + sw - bw, record.h + sh - bh, true)
end

-- Every frame, for a window's contents, with getters only. The owner re-popped its window: it is ghosted
-- again before it shows or takes a click. The owner gave it new children: they are adopted, so a window
-- that swaps its page on every click doesn't go blank.
local function watchFrame(src, embedEntry, shell)
	-- Hidden or shown by its owner: the tab says so. A window that takes the mouse brings the cursor
	-- when it comes back, as it did when it first opened, and takes it away again if it brought it.
	local ownerHidden = not shell:IsVisible()
	if ownerHidden ~= (embedEntry.ownerHidden == true) then
		embedEntry.ownerHidden = ownerHidden
		embedEntry.box:SetOwnerHidden(ownerHidden)
		if ownerHidden and embedEntry.cursor then
			embedEntry.cursor = nil
			Input.SetCursorMode(false)
		elseif not ownerHidden and embedEntry.original.mouse and shell:IsPopup() and not Input.cursorMode then
			embedEntry.cursor = true
			Input.SetCursorMode(true)
		end
	end
	if shell:IsMouseInputEnabled() or shell:IsKeyboardInputEnabled() or shell:GetAlpha() > 0 then hideShell(embedEntry) end
	local b = embedEntry.backdrop
	if b and IsValid(b.panel) and (b.panel:IsMouseInputEnabled() or b.panel:GetAlpha() > 0) then hideBackdrop(b) end
	if shell:ChildCount() ~= embedEntry.count then adoptChildren(embedEntry, true) end
	local box = embedEntry.box
	if embedEntry.ownerHidden or not box:IsVisible() or not IsValid(box:GetParent()) then return end
	followTab(shell, box)
	applyOwnerSize(src, embedEntry, shell, box)
end

function Embed.Frame()
	for id, left in pairs(fronting) do
		if Layout.Get(id) then Desktop.Front(id) end
		fronting[id] = left > 1 and left - 1 or nil
	end
	for src, embedEntry in pairs(Embed.live) do
		local shell = embedEntry.shell
		if embedEntry.mode == "embed" and IsValid(shell) and not shell:IsMarkedForDeletion() then watchFrame(src, embedEntry, shell) end
	end
end

-- Panels that are gone, or that their owner took back out of the box, are no longer ours to return.
local function prune(embedEntry)
	for n = #embedEntry.moved, 1, -1 do
		local p = embedEntry.moved[n].panel
		if not IsValid(p) or p:IsMarkedForDeletion() or p:GetParent() ~= embedEntry.box.inner then
			Embed.byPanel[p] = nil
			table.remove(embedEntry.moved, n)
		end
	end
end

-- Whether src's part was taken back too often to try again.
local function fighting(src)
	local f, now = fights[src], RealTime()
	if not f or now - f.since > FIGHT_TIME then
		f = { since = now, n = 0 }
		fights[src] = f
	end
	f.n = f.n + 1
	return f.n >= FIGHT_MAX
end

-- Four times a second. The owner removed its window or the part: release, which removes what it left
-- behind, and the tab waits (or goes, if it was for this session). A part can also lose its place
-- (its owner removed what held it: the part goes too) or be taken back by its owner (it is the owner's
-- again, and the tab waits for it to settle somewhere).
local function checkStillOwned(src, embedEntry)
	local record, i = Layout.Find(src)
	if not record then return Embed.Release(src) end
	local shell = embedEntry.shell
	-- Something in the window removed its parent, which was our box: it meant the window.
	if embedEntry.mode == "embed" and IsValid(shell) and not (IsValid(embedEntry.box) and IsValid(embedEntry.box.inner)) then shell:Remove() end
	local gone = not IsValid(shell) or shell:IsMarkedForDeletion() or not IsValid(embedEntry.target) or embedEntry.target:IsMarkedForDeletion()
	local tookBack = false
	if embedEntry.mode == "part" and not gone then
		embedEntry.orphaned = not IsValid(embedEntry.placeholder)
		tookBack = not embedEntry.orphaned and embedEntry.target:GetParent() ~= embedEntry.box.inner
		gone = embedEntry.orphaned or tookBack
		-- Moved inside its tab by something the shield doesn't cover: it fills the tab again.
		if not gone then
			local x, y = embedEntry.target:GetPos()
			if x ~= 0 or y ~= 0 then embedEntry.box.inner:InvalidateLayout() end
		end
	end
	if gone then
		Embed.Release(src)
		if record.tabs[i].adopt.recipe.kind == "session" then
			Layout.UnpinTab(record.id, i)
		elseif tookBack and fighting(src) then
			notification.AddLegacy(PP.L("embed.fighting", Layout.TabTitle(record.tabs[i])), NOTIFY_HINT, 8)
			Layout.UnpinTab(record.id, i)
		else
			PP.Recipes.StartCatching()
		end
		return
	end
	if embedEntry.mode == "embed" then prune(embedEntry) end
end

function Embed.Check()
	for src, embedEntry in pairs(Embed.live) do checkStillOwned(src, embedEntry) end
end

-- The C menu takes the active tool's settings out of the tool menu to show them in its corner, and
-- puts them back when it closes. With the tool menu pinned (or the part of it that holds them), that
-- left a blank in the pinned window for as long as the C menu was open: they stay where they
-- are, on screen already, and the C menu shows no copy.
hook.Add("ContextMenuShowTool", "PinnedPanels.Embed", function()
	local p = spawnmenu.ActiveControlPanel()
	while IsValid(p) do
		if p.ClassName == "PinnedPanelsEmbedBox" then return false end
		p = p:GetParent()
	end
end)

-- Tabs that were unpinned let go of their panels at once.
hook.Add("PinnedPanelsChanged", "PinnedPanels.Embed", function(kind)
	if kind ~= "windows" and kind ~= "tabs" then return end
	for src in pairs(Embed.live) do
		if not Layout.Find(src) then Embed.Release(src, true) end
	end
end)

-- An embedded panel that needs the keyboard (an editor that isn't a DTextEntry) gives its window
-- the keyboard when clicked in cursor mode, until a click elsewhere; leaving cursor mode takes it back
-- (Desktop.UpdateStates).
local keyboardWindow

function giveKeyboard(windowPanel)
	if IsValid(keyboardWindow) and keyboardWindow ~= windowPanel then keyboardWindow:SetKeyboardInputEnabled(false) end
	keyboardWindow = windowPanel
	if IsValid(windowPanel) then windowPanel:SetKeyboardInputEnabled(true) end
end

hook.Add("VGUIMousePressed", "PinnedPanels.Embed", function(panel)
	local p = panel
	while IsValid(p) do
		local embedEntry = Embed.byPanel[p]
		if embedEntry then
			local record, i = Layout.Find(embedEntry.box.src)
			if record and record.tabs[i].adopt.needsKeyboard and Input.Interactive() then return giveKeyboard(Desktop.panels[record.id]) end
			break
		end
		p = p:GetParent()
	end
	giveKeyboard(nil)
end)

hook.Add("GUIMousePressed", "PinnedPanels.Embed", function() giveKeyboard(nil) end)
