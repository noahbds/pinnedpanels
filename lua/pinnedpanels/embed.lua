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
-- Our window's chrome around a tab's content, in design pixels (PP.Theme.S): its edges, and its header
-- when there is no title strip to crop.
local CHROME_W, CHROME_H, CHROME_HEADER = 10, 4, 29
local BIG, BIG_START = 0.8, 0.6 -- of the screen, each way
local CHROME = PP.Compat.DFRAME_CHROME
-- From embed_shield.lua.
local forwardMethodsTo, redirectPlacementToPlaceholder = Embed.ForwardMethodsTo, Embed.RedirectPlacement
local undoPlacementRedirect, paintPlaceholder = Embed.UndoPlacementRedirect, Embed.PaintPlaceholder
local overrideShellVisibility, unseenShell = Embed.OverrideShellVisibility, Embed.RestoreShellVisibility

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

-- ── Moving panels ───────────────────────────────────────────

local function remember(p)
	local x, y = p:GetPos()
	return {
		panel = p,
		parent = p:GetParent(),
		dock = p:GetDock(),
		margin = { p:GetDockMargin() },
		x = x,
		y = y,
		w = p:GetWide(),
		h = p:GetTall(),
		z = p:GetZPos()
	}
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
			if bornInShell and embedEntry.original.mouse
				and not c:IsMouseInputEnabled() then
				c:SetMouseInputEnabled(true)
			end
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
		if p ~= shell and p:IsVisible() and p:IsPopup() and p:ChildCount() == 0 and isfunction(p.Paint)
			and PP.Recipes.FileOf(p.Paint) == from
			and PP.Recipes.Refusal(p, p) == "refuse.scene" then
			return {
				panel = p,
				alpha = p:GetAlpha(),
				mouse = p:IsMouseInputEnabled(),
				keyboard = p:IsKeyboardInputEnabled()
			}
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
		embedEntry.original = {
			alpha = shell:GetAlpha(),
			mouse = shell:IsMouseInputEnabled(),
			keyboard = shell:IsKeyboardInputEnabled()
		}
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
	local S = PP.Theme.S
	local id, src = Layout.PinAdopted(adoptRec, x - S(CHROME_W) / 2, y - S(CHROME_H), w + S(CHROME_W),
		h - strip + S(CHROME_HEADER) + S(CHROME_H))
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

-- A moved panel goes back to its parent. A part goes back as its owner has its place now, which the
-- placeholder kept; anything else as it was when it was moved.
local function putBack(embedEntry, m)
	local p = m.panel
	reparent(p, m.parent)
	local placeholder = embedEntry.placeholder
	if IsValid(placeholder) then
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
end

-- Every panel moved into the tab goes back to its parent, in order; if the owner removed its window or
-- the place a panel was in, the panel goes too. One its owner already took back is left where it is.
local function returnMovedPanels(embedEntry)
	local shellAlive = IsValid(embedEntry.shell) and not embedEntry.shell:IsMarkedForDeletion()
	for _, m in ipairs(embedEntry.moved) do
		local p, parent = m.panel, m.parent
		Embed.byPanel[p] = nil
		if IsValid(p) and not p:IsMarkedForDeletion() and p:GetParent() == embedEntry.box.inner then
			local parentAlive = IsValid(parent) and not parent:IsMarkedForDeletion()
			if not embedEntry.orphaned and parentAlive and shellAlive then
				putBack(embedEntry, m)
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
end

-- The emptied window gets back its place, size, alpha and input, and its backdrop with it. close: the
-- player unpinned it, so it is closed as its own close button would instead of coming back on screen;
-- one without a Close is hidden if it is a popup. Returns whether the window is still there.
local function restoreShell(embedEntry, close)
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
	if not (o and alive) then return alive end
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
	return alive
end

-- Gives everything back: the moved panels to their parents, the shell its place and input. close: the
-- player unpinned it (see restoreShell).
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
	returnMovedPanels(embedEntry)
	local alive = restoreShell(embedEntry, close)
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
	if not IsValid(panel) or panel.drag or panel.resize or panel.animating or panel.editing
		or record.state ~= PP.State.NORMAL then
		return
	end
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
	if shell:IsMouseInputEnabled() or shell:IsKeyboardInputEnabled()
		or shell:GetAlpha() > 0 then
		hideShell(embedEntry)
	end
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
		if embedEntry.mode == "embed" and IsValid(shell)
			and not shell:IsMarkedForDeletion() then
			watchFrame(src, embedEntry, shell)
		end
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

-- A window that names what it shows (E2's editor names the open file) gives its tab that name, unless
-- the player named the tab (Layout.TabTitle).
local function followTitle(embedEntry, shell)
	local title = PP.Recipes.ShownTitle(shell)
	if title == embedEntry.liveTitle then return end
	embedEntry.liveTitle = title
	hook.Run("PinnedPanelsAdoptChanged")
end

function Embed.LiveTitle(src)
	local embedEntry = Embed.live[src]
	return embedEntry and embedEntry.liveTitle
end

-- The smallest an embedded window can be made, as its owner says (a DFrame's SetMinWidth/MinHeight), or
-- nil. Its size is the tab's.
function Embed.MinSize(src)
	local embedEntry = Embed.live[src]
	local shell = embedEntry and embedEntry.mode == "embed" and embedEntry.shell
	if not IsValid(shell) or not isfunction(shell.GetMinWidth) or not isfunction(shell.GetMinHeight) then return end
	local ok, w, h = pcall(function() return shell:GetMinWidth(), shell:GetMinHeight() end)
	if ok and isnumber(w) and isnumber(h) then return w, h, embedEntry.box end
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
	if embedEntry.mode == "embed" and IsValid(shell)
		and not (IsValid(embedEntry.box) and IsValid(embedEntry.box.inner)) then
		shell:Remove()
	end
	local gone = not IsValid(shell) or shell:IsMarkedForDeletion() or not IsValid(embedEntry.target)
		or embedEntry.target:IsMarkedForDeletion()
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
			PP.Notify("hint", PP.L("embed.fighting", Layout.TabTitle(record.tabs[i])))
			Layout.UnpinTab(record.id, i)
		else
			PP.Recipes.StartCatching()
		end
		return
	end
	if embedEntry.mode == "embed" then
		prune(embedEntry)
		followTitle(embedEntry, shell)
	end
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
			if record and record.tabs[i].adopt.needsKeyboard
				and Input.Interactive() then
				return giveKeyboard(Desktop.panels[record.id])
			end
			break
		end
		p = p:GetParent()
	end
	giveKeyboard(nil)
end)

hook.Add("GUIMousePressed", "PinnedPanels.Embed", function() giveKeyboard(nil) end)
