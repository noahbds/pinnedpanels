-- Adopted panels' identity: a panel's signature, the refusals, what is worth pinning, how a pinned
-- panel comes back (its recipe) and what to suggest. Catching a waiting pin's window when it appears is
-- catch.lua's; taking and releasing a panel is Embed's; what opened a window is trace.lua's.

local PP = PinnedPanels
PP.Recipes = PP.Recipes or {}
local Recipes = PP.Recipes
local Layout, Desktop = PP.Layout, PP.Desktop

local SCAN_LIMIT = 200
local MAX_TITLE = PP.Limits.MAX_TITLE

-- Files whose functions say nothing about who made a panel: Derma, the base libraries and us.
local STOCK_DIRS = { "lua/vgui/", "lua/derma/", "lua/includes/", "lua/pinnedpanels/" }
local PREFERRED = { "Init", "Paint", "PerformLayout", "OnClose", "Think" }
-- What is known about classes (classes.lua); tables other addons add to through the API.
local Classes = PP.Classes
local TRANSIENT, WEB = Classes.transient, Classes.web
local WHOLE, PIECE, CLICK, SHOWN = Classes.whole, Classes.piece, Classes.click, Classes.shown

-- ── Signature ───────────────────────────────────────

local function isStockFile(src)
	if not src or src == "" then return true end
	local first = src:sub(1, 1)
	if first == "[" or first == "=" then return true end
	for _, dir in ipairs(STOCK_DIRS) do
		if src:sub(1, #dir) == dir then return true end
	end
	return false
end

-- A function's file never changes, and the walk below asks about every function of up to SCAN_LIMIT
-- panels: each is looked up once.
local files = setmetatable({}, { __mode = "k" })
local function fileOf(fn)
	local src = files[fn]
	if src == nil then
		local info = debug.getinfo(fn, "S")
		src = info and info.short_src or false
		files[fn] = src
	end
	return src or nil
end
Recipes.FileOf = fileOf

-- The file of a panel's own functions, other than skip: the preferred ones first, else the first
-- file by name so the answer is the same every time.
local function panelSourceFile(p, skip)
	local t = p:GetTable()
	for _, name in ipairs(PREFERRED) do
		local fn = rawget(t, name)
		local src = isfunction(fn) and fileOf(fn)
		if src and src ~= skip and not isStockFile(src) then return src end
	end
	local best
	for _, fn in pairs(t) do
		if isfunction(fn) then
			local src = fileOf(fn)
			if src ~= skip and not isStockFile(src) and (not best or src < best) then best = src end
		end
	end
	return best
end

-- The file that built a panel: its own functions, else its children's (a plain DFrame whose buttons have
-- DoClick functions), breadth first. Then a second file from the same walk, if there is one: a window
-- made by a UI library has the library's file first, and what tells it from that library's other
-- windows is whose code filled it.
function Recipes.SourceFile(panel)
	local queue, head, src = { panel }, 1, nil
	while queue[head] and head <= SCAN_LIMIT do
		local p = queue[head]
		head = head + 1
		src = src or panelSourceFile(p)
		local other = src and panelSourceFile(p, src)
		if other then return src, other end
		for _, c in ipairs(p:GetChildren()) do queue[#queue + 1] = c end
	end
	return src
end

-- The Workshop addon or gamemode a file comes from, nil for the base game. Cached per file.
local addons = {}
function Recipes.Addon(src)
	if not src then return nil end
	if addons[src] ~= nil then return addons[src] or nil end
	local name = src:match("^addons/([^/]+)/") or src:match("^gamemodes/([^/]+)/")
	if not name then
		for _, a in ipairs(engine.GetAddons()) do
			if a.mounted and file.Exists(src, a.title) then
				name = a.title
				break
			end
		end
	end
	addons[src] = name or false
	return name
end

-- Stock controls and ours don't identify anything. A class is stock when none of its functions
-- comes from an addon: being registered through Derma doesn't make it so, addons do that too.
local stock = {}
local function isStockClass(class)
	if class:sub(1, 12) == "PinnedPanels" then return true end
	if stock[class] == nil then
		local found = true
		for _, fn in pairs(vgui.GetControlTable(class) or {}) do
			if isfunction(fn) and not isStockFile(fileOf(fn)) then
				found = false
				break
			end
		end
		stock[class] = found
	end
	return stock[class]
end

local function titleOf(p)
	if not isfunction(p.GetTitle) then return nil end
	-- A frame that removed its title label still has DFrame's GetTitle, which reads it.
	local ok, title = pcall(p.GetTitle, p)
	if not ok or not isstring(title) or title == "" then return nil end
	return PP.Util.Truncate(title, MAX_TITLE)
end

Recipes.TitleOf = titleOf

-- Whether a panel types without a text field the game knows of: a web page (Starfall's editor) or an
-- addon's own panel that reads keys (E2's editor). Such a window needs the keyboard given to it; a text
-- field asks for it by itself. At most WANTS_KEYBOARD_LOOK panels are looked at.
local WANTS_KEYBOARD_LOOK = 400
local KEY_HANDLERS = { "OnKeyCodeTyped", "OnKeyCodePressed" }
function Recipes.WantsKeyboard(root)
	local looked = 0
	local function readsKeys(p)
		looked = looked + 1
		if looked > WANTS_KEYBOARD_LOOK then return false end
		if PP.Nav.IsHTML(p) then return true end
		for _, name in ipairs(KEY_HANDLERS) do
			local fn = p[name]
			if isfunction(fn) and not isStockFile(fileOf(fn)) then return true end
		end
		for _, child in ipairs(p:GetChildren()) do
			if readsKeys(child) then return true end
		end
		return false
	end
	return readsKeys(root)
end

-- class is kept only when it says more than the stock base it came from.
function Recipes.Signature(panel)
	local class = panel.ClassName
	if not isstring(class) or isStockClass(class) then class = nil end
	local base = panel.Base or panel.ClassName or panel:GetClassName()
	local src, src2 = Recipes.SourceFile(panel)
	local w, h = panel:GetSize()
	return {
		src = src,
		src2 = src2,
		addon = Recipes.Addon(src),
		class = class,
		base = isstring(base) and base or nil,
		title = titleOf(panel),
		w = w,
		h = h,
		hud = panel:GetParent() ~= vgui.GetWorldPanel(),
		popup = panel:IsPopup(),
		desktop = PP.Openers.DesktopId(panel),
	}
end

-- How well a live panel's signature (cand) matches a saved one: nil when it can't be that panel.
-- Strong when the file or class agrees and nothing else disagrees; a weak match asks the player once.
function Recipes.Match(sig, cand)
	-- A desktop widget's window is known by the widget it is.
	if sig.desktop then
		if cand.desktop ~= sig.desktop then return nil end
		return 10, true
	end
	if sig.src and cand.src ~= sig.src then return nil end
	if sig.class and cand.class ~= sig.class then return nil end
	local strong = sig.src ~= nil or sig.class ~= nil
	local sameTitle = sig.title ~= nil and cand.title == sig.title
	if not strong and not sameTitle then return nil end
	-- One file can make several windows: without a class, another title makes it a question. An addon's
	-- update can also rename its window.
	if not sig.class and sig.title and cand.title and not sameTitle then strong = false end
	-- Other files in its tree: likely another window of the same library. A question, not a refusal,
	-- since a window filled differently this time shows the same way.
	local sameTree = sig.src2 ~= nil and cand.src2 == sig.src2
	if sig.src2 and not sameTree then strong = false end
	local score = (sig.src and 4 or 0) + (sig.class and 3 or 0) + (sameTitle and 2 or 0) + (sameTree and 2 or 0)
	if sig.w and math.abs(cand.w - sig.w) < 8 and math.abs(cand.h - sig.h) < 8 then score = score + 1 end
	return score, strong
end

local sheetTabName

local function phrase(text)
	return PP.Util.Phrase(text)
end

-- A name for lists: the window title, else its class, else its addon.
-- Parts everyone knows by another name than their class.
local NAMES = { CreationMenu = "name.creation_menu", ToolMenu = "name.tool_menu" }

-- A class as words: "ContentContainer" → "Content Container", "xlib_Panel" → "xlib Panel".
local function spaced(class)
	return (class:gsub("_", " "):gsub("(%l)(%u)", "%1 %2"))
end

function Recipes.PinTitle(adopt)
	local s = adopt.signature
	-- A part is named after itself, not after the window it came from: two parts of the spawn menu are
	-- the creation menu and the tool menu, not twice "sandbox". A stock class says nothing, so then the
	-- window does.
	local last = s.path and s.path[#s.path]
	if last and isstring(last.class) and not isStockClass(last.class) then
		return NAMES[last.class] and PP.L(NAMES[last.class]) or spaced(last.class)
	end
	if s.title then return phrase(s.title) end
	if s.desktop then return PP.Sources.Title(PP.Src.Make("desktop", s.desktop)) end
	-- Its addon says more than a class like "xlib_Panel" does.
	return s.addon or (s.class and spaced(s.class)) or PP.L("adopt.window")
end

-- The title a live window shows now, if it has one.
function Recipes.ShownTitle(panel)
	local title = titleOf(panel)
	return title and phrase(title) or nil
end

-- A live panel's name, for the picker: its title, else its class or base.
function Recipes.LiveTitle(sig)
	if sig.title then return phrase(sig.title) end
	return sig.class or sig.base or PP.L("adopt.window")
end

function Recipes.AddonName(sig)
	return sig.addon or PP.L("adopt.base_game")
end

-- ── What can be taken ─────────────────────────────────

-- Every panel that is a window somewhere besides the world panel: the children of the two other
-- roots, the HUD panel and the one ParentToHUD uses. That second root has no getter, so it is found
-- once by parenting a probe panel to it. (Walking vgui.GetAll() for them took 64 ms with 8,000 panels.)
local parentToHudRoot
local function hudRoots()
	if not IsValid(parentToHudRoot) then
		local probe = vgui.Create("Panel")
		probe:ParentToHUD()
		parentToHudRoot = probe:GetParent()
		probe:Remove()
	end
	return { GetHUDPanel(), parentToHudRoot }
end

function Recipes.HudPanels()
	local panels = {}
	for _, root in ipairs(hudRoots()) do
		if IsValid(root) then
			for _, p in ipairs(root:GetChildren()) do panels[#panels + 1] = p end
		end
	end
	return panels
end

function Recipes.TopLevels()
	local out = vgui.GetWorldPanel():GetChildren()
	for _, p in ipairs(Recipes.HudPanels()) do out[#out + 1] = p end
	return out
end

local ours = PP.Util.InOurPanel

-- Whether a panel is already pinned: an embedded window's shell or an embedded panel.
function Recipes.Owner(p)
	return PP.Embed.shells[p] or PP.Embed.byPanel[p]
end

-- A menu of any class: addons with their own menu controls still mark them as Derma's do. The option
-- list tells a menu from a combo box, which carries the same mark.
local function isMenu(p)
	return PP.Compat.IsMenuComponent(p) and isfunction(p.AddOption)
end

-- A full-screen panel that paints itself is a scene over the world (a character screen, a weapon
-- bench), not a window.
-- So is a full-screen layer that isn't a window at all: a web page over the whole screen (an addon's
-- HUD drawn in HTML), or anything that size that takes no clicks.
local function isScene(p)
	if p:GetWide() < ScrW() or p:GetTall() < ScrH() then return false end
	if WEB[p:GetClassName()] or not p:IsMouseInputEnabled() then return true end
	return isfunction(p.Paint) and not isStockFile(fileOf(p.Paint))
end

-- The spawn menu and the C menu: made once by the gamemode and kept, shown and hidden with their keys.
-- They can't be pinned whole, a part of them can, and nothing has to open them: they are always there.
function Recipes.IsMenuRoot(p)
	return p == g_SpawnMenu or p == g_ContextMenu
end

-- Making another one of these is never how a pin comes back.
local function menuRootClass(class)
	return (IsValid(g_SpawnMenu) and g_SpawnMenu.ClassName == class)
		or (IsValid(g_ContextMenu) and g_ContextMenu.ClassName == class)
end

-- Why panel (root's window, or root itself) can't be pinned: a code ("refuse.root", …), or nil. The
-- codes were once shown to the player; the picker now passes over what can't be pinned.
function Recipes.Refusal(panel, root)
	if not IsValid(panel) or panel:IsMarkedForDeletion() then return "refuse.gone" end
	if ours(panel) then return "refuse.ours" end
	if TRANSIENT[panel.ClassName] or isMenu(panel) then return "refuse.transient" end
	local p = panel
	while IsValid(p) do
		if p:IsModal() then return "refuse.modal" end
		p = p:GetParent()
	end
	if Recipes.Owner(panel) then return "refuse.pinned" end
	-- Its addon said it is never to be pinned (classes.lua, PinnedPanels.SetProfile).
	local profile = Classes.ProfileFor({ class = panel.ClassName, src = (Recipes.SourceFile(panel)) })
	if profile and profile.pinnable == false then return "refuse.profile" end
	if panel == root
		and (panel == g_SpawnMenu or panel == g_ContextMenu or panel == GetHUDPanel()) then
		return "refuse.root"
	end
	if isScene(panel) then return "refuse.scene" end
end

local function classOf(p)
	return p.ClassName or p:GetClassName()
end

-- ── What is worth pinning ─────────────────────────────
-- A player pins something to keep using or watching it while playing: a window, a page, a list, a
-- group of settings, a preview, a map, and also one thing to click out of any of those: a button, a
-- spawn icon, a tick box, a slider, a row of a list. What is never offered is what nobody would use
-- alone: the pieces a control is built from (a scroll bar, a divider's bar, a sheet's strip of tabs),
-- plain text and pictures that take no click, and holders with nothing in them. The picker offers only
-- what passes here.

-- A panel is known by its class or any class that one is based on (an addon's "ContentIcon" is a
-- DButton), down to the engine's own. The nearest one that says something decides.

local MIN_PART_W, MIN_PART_H = 80, 40   -- a holder smaller than this is a row
local MIN_CLICK_W, MIN_CLICK_H = 12, 12 -- one control can be as small as a tick box

-- A class and the ones it is based on, nearest first, ending with the engine's.
function Recipes.Lineage(p)
	local out, seen = {}, {}
	local c = isstring(p.ClassName) and p.ClassName or (isstring(p.Base) and p.Base) or nil
	while isstring(c) and not seen[c] and #out < 24 do
		seen[c] = true
		out[#out + 1] = c
		local t = vgui.GetControlTable(c)
		c = t and t.Base
	end
	local engine = p:GetClassName()
	if not seen[engine] then out[#out + 1] = engine end
	return out
end

local kinds = {} -- nearest Lua class -> "whole", "piece", "click", "shown" or false (a holder)

-- Forgets what was worked out, after another addon said how its classes are to be treated.
function Recipes.ForgetKinds()
	table.Empty(kinds)
end

local function controlKind(p)
	local key = isstring(p.ClassName) and p.ClassName or (isstring(p.Base) and p.Base) or p:GetClassName()
	local kind = kinds[key]
	if kind == nil then
		kind = false
		for _, c in ipairs(Recipes.Lineage(p)) do
			kind = WHOLE[c] and "whole" or PIECE[c] and "piece" or CLICK[c] and "click" or SHOWN[c] and "shown"
			if kind then break end
		end
		kinds[key] = kind or false
	end
	return kind
end

local shown = PP.Util.Drawn

-- Whether an addon gave p something to do when clicked: a label or a bare panel used as a button.
local HANDLERS = { "DoClick", "DoRightClick", "DoDoubleClick", "OnMousePressed", "OnMouseReleased" }
local function handlesClicks(p)
	for _, name in ipairs(HANDLERS) do
		local fn = p[name]
		if isfunction(fn) and not isStockFile(fileOf(fn)) then return true end
	end
	return false
end

-- Whether p is one thing to click.
local function clickable(p, kind)
	if not p:IsMouseInputEnabled() then return false end
	return kind == "click" or ((kind == "shown" or kind == false) and handlesClicks(p))
end

-- Whether p is something to click, drag or type in (a button, an entry, a label an addon made clickable).
function Recipes.TakesClicks(p)
	return clickable(p, controlKind(p))
end

-- Whether there is something in a holder: it holds at least two things, the one thing it holds has
-- something in it, or it is empty but draws itself with an addon's code (a map, a graph).
local function hasContent(p, depth)
	local kind = controlKind(p)
	if kind == "whole" then return true end
	if kind then return clickable(p, kind) end
	local n, only = 0, nil
	for _, c in ipairs(p:GetChildren()) do
		if shown(c) then
			n, only = n + 1, c
			if n > 1 then return true end
		end
	end
	if n == 0 then return (isfunction(p.Paint) and not isStockFile(fileOf(p.Paint))) or clickable(p, kind) end
	return depth < 6 and hasContent(only, depth + 1)
end

-- What one control is called: what is written on it, else what a spawn icon is of, else its class.
-- nil for anything that isn't one control.
function Recipes.ControlName(p)
	if controlKind(p) ~= "click" then return nil end
	local tries = {
		function() return p:GetText() end,
		function() return PP.Compat.NiceName(p) end,
		function() return p:GetTooltip() end,
		function() return string.StripExtension(string.GetFileFromFilename(p:GetModelName())) end,
	}
	for _, try in ipairs(tries) do
		local ok, text = pcall(try)
		if ok and isstring(text) and text:Trim() ~= "" then
			text = text:Trim()
			return PP.Util.Truncate(phrase(text), MAX_TITLE)
		end
	end
	return Recipes.Lineage(p)[1]
end

-- Whether a part is worth a window of its own.
function Recipes.Worth(panel)
	local w, h = panel:GetSize()
	local kind = controlKind(panel)
	if kind == "piece" then return false end
	if clickable(panel, kind) then return w >= MIN_CLICK_W and h >= MIN_CLICK_H end
	if w < MIN_PART_W or h < MIN_PART_H then return false end
	-- A scroll panel's canvas is the scroll panel (Recipes.Take).
	local parent = panel:GetParent()
	if PP.Util.CanvasOf(parent) == panel then return false end
	return hasContent(panel, 0)
end

-- Whether the picker offers panel: nothing refuses it, and a part of a window is worth pinning.
function Recipes.Pickable(panel, root)
	if Recipes.Refusal(panel, root) then return false end
	return panel == root or Recipes.Worth(panel)
end

-- A part's place in its window, from the root down: at each step the child's class, which one of
-- its parent's children of that class it is (n), and its place among all of them (i). The place alone
-- doesn't hold: the spawn menu's children aren't in the same order from one session to the next.
-- nil when part isn't in root (any more: pinned meanwhile, it is in one of our windows).
function Recipes.Path(root, part)
	local path, p = {}, part
	while p ~= root do
		local parent = p:GetParent()
		if not IsValid(parent) then return nil end
		local class, n = classOf(p), 0
		for i, c in ipairs(parent:GetChildren()) do
			if classOf(c) == class then n = n + 1 end
			if c == p then
				table.insert(path, 1, { i = i, n = n, class = class })
				break
			end
		end
		p = parent
	end
	return path
end

-- The same part in a window made again, or nil when the window is laid out differently now. A step is
-- the n-th child of its class; a path saved before n was kept takes the child at its old place if the
-- class agrees, else the only child of that class.
function Recipes.FollowPath(root, path)
	local p = root
	for _, step in ipairs(path) do
		local kids = p:GetChildren()
		local found
		if not step.class then
			found = kids[step.i]
		else
			local same = {}
			for _, c in ipairs(kids) do
				if classOf(c) == step.class then same[#same + 1] = c end
			end
			if step.n then
				found = same[step.n]
			else
				local at = kids[step.i]
				found = (IsValid(at) and classOf(at) == step.class) and at or (#same == 1 and same[1] or nil)
			end
		end
		if not IsValid(found) then return nil end
		p = found
	end
	return p
end

-- ── Suggestions ─────────────────────────────────────────────

-- The window a picked panel belongs to: its top-level panel, or a desktop widget's window, which is a child
-- of the C menu rather than top-level.
function Recipes.RootFor(panel, root)
	local p = panel
	while IsValid(p) and p ~= root do
		if PP.Openers.DesktopId(p) then return p end
		p = p:GetParent()
	end
	return root
end

-- Whether a panel is a window: just below a root (the world panel, or the HUD's), or a desktop widget's
-- window in the C menu.
function Recipes.IsWindow(p)
	local parent = p:GetParent()
	return not IsValid(parent) or not IsValid(parent:GetParent()) or PP.Openers.DesktopId(p) ~= nil
end

-- What pinning panel (root, or a part of root) would do: embed it. A desktop widget's own window
-- comes back by being opened as the C menu does; anything else through the command that is tied to it
-- (Openers.Best), else when its addon opens it. Recreating its class is never suggested, only offered
-- (Recipes.Choices): most windows need what their opener does around the panel.
function Recipes.Suggest(panel, root)
	local sig = Recipes.Signature(root)
	local info = { mode = panel ~= root and "part" or "embed", part = panel ~= root, signature = sig }
	-- A part of the spawn menu or the C menu: nothing opens those, they are made once and kept. A
	-- command from the gamemode's files was once guessed for them (a tool panel that "reopened" with
	-- the player model window's command).
	if Recipes.IsMenuRoot(root) then
		info.commands, info.always, info.recipe = {}, true, { kind = "watch" }
		return info
	end
	info.commands = PP.Openers.Commands(sig)
	local best = PP.Openers.Best(info.commands)
	-- The command it was seen being opened by is no guess (Trace): it comes before the best guess.
	local seen = PP.Trace and PP.Trace.Of(root)
	if sig.desktop then
		info.recipe = { kind = "desktop", id = sig.desktop }
	elseif seen then
		info.recipe = seen
	elseif best then
		info.recipe = { kind = "command", command = best, confirmed = true }
	else
		info.recipe = { kind = "watch" }
	end
	return info
end

-- The recipes the player can choose instead, the suggested one first. Commands chosen here are the
-- player's own choice, so they are allowed (only holds back imported ones).
function Recipes.Choices(info)
	local list = { info.recipe }
	local function add(r)
		if r.kind ~= info.recipe.kind or r.command ~= info.recipe.command then list[#list + 1] = r end
	end
	local class = info.signature.class
	if info.signature.desktop then add({ kind = "desktop", id = info.signature.desktop }) end
	if class and vgui.GetControlTable(class)
		and not menuRootClass(class) then
		add({ kind = "class", class = class })
	end
	for _, c in ipairs(info.commands) do add({ kind = "command", command = c.name, confirmed = true }) end
	add({ kind = "watch" })
	add({ kind = "session" })
	return list
end

-- The name on the tab that shows panel, when panel is a page of a tab sheet.
function sheetTabName(panel)
	local sheet = panel:GetParent()
	local items = PP.Compat.Items(sheet)
	if not items then return nil end
	for _, item in pairs(items) do
		if istable(item) and item.Panel == panel then
			local name = item.Name
			if not isstring(name) and IsValid(item.Tab) then name = item.Tab:GetText() end
			if isstring(name) and name ~= "" then return phrase(name) end
		end
	end
end

Recipes.SheetTabName = sheetTabName

-- What is written at the top of a category ("Construction", in the tool list).
local function headerName(panel)
	local header = PP.Compat.Header(panel)
	if header and isfunction(header.GetText) then
		local text = phrase(header:GetText():Trim())
		if text ~= "" then return PP.Util.Truncate(text, MAX_TITLE) end
	end
end

-- What a live panel is called where the player chooses one (the picker's card and list, the pin
-- button's): what is written on a control, the tab that shows a page, what is written at the top of a
-- category, the name everyone knows it by, its title, else its own class ("DColorMixer" says more
-- than the "DPanel" a signature keeps for it).
function Recipes.PartName(panel)
	local control = Recipes.ControlName(panel)
	if control then return control end
	local tab = sheetTabName(panel)
	if tab then return tab end
	local header = headerName(panel)
	if header then return header end
	local class = Recipes.Lineage(panel)[1]
	if NAMES[class] then return PP.L(NAMES[class]) end
	local title = titleOf(panel)
	if title then return phrase(title) end
	-- A window without a title of its own is called what its pin will be: after its addon ("ULX" says
	-- more than "xlib_Panel", "Rareload" more than "DFrame").
	if Recipes.IsWindow(panel) then return Recipes.PinTitle({ signature = Recipes.Signature(panel) }) end
	return class or PP.L("adopt.window")
end

-- Pins panel (root, or a part of root) in the given mode with the given recipe. Returns the window id.
-- waiting: the pinned window is made now and takes the panel when it is caught.
function Recipes.Take(panel, root, mode, recipe, waiting)
	-- A scroll panel's canvas is a piece of it, not a panel of its own: taken alone, its owner can no
	-- longer scroll it or reach what is in it (a tool list stops clearing its selected row). The scroll
	-- panel is what is meant.
	while panel ~= root do
		local parent = panel:GetParent()
		if PP.Util.CanvasOf(parent) ~= panel then break end
		panel = parent
	end
	if panel == root and mode == "part" then mode = "embed" end
	-- A tool's page in the spawn menu is the spawn menu's: it takes the page back and lays it out again
	-- every time the tool is chosen. The tool itself is pinned instead, with a page of its own.
	if panel.ClassName == "ControlPanel" and isstring(panel.Name) and PP.Sources.catalogue[PP.Src.Make("tool", panel.Name)] then
		return Desktop.PinSource(PP.Src.Make("tool", panel.Name))
	end
	-- Only a window is taken whole. A panel that sits inside one by now (a tool's page, recorded as it
	-- was made and then put in the spawn menu) is a part of it: emptied like a window, its children
	-- would lose the parent they call into.
	if mode ~= "part" and not Recipes.IsWindow(root) then
		panel, mode = root, "part"
		while not Recipes.IsWindow(root) do root = root:GetParent() end
	end
	local adopt = {
		mode = mode,
		recipe = recipe,
		signature = Recipes.Signature(root),
		needsKeyboard = root:IsKeyboardInputEnabled() or Recipes.WantsKeyboard(panel)
	}
	-- What its addon is known to need (classes.lua): the keyboard, and how it opens when we would
	-- otherwise wait to see.
	local profile = mode ~= "part" and Classes.ProfileFor({
		class = root.ClassName,
		src = adopt.signature.src,
		base = adopt.signature.base
	})
	if profile then
		if profile.needsKeyboard then adopt.needsKeyboard = true end
		if istable(profile.recipe) and (not recipe or recipe.kind == "watch") then
			adopt.recipe = table.Copy(profile.recipe)
		end
	end
	if mode == "part" then
		adopt.signature.path = Recipes.Path(root, panel)
		if not adopt.signature.path then return nil end
	end
	-- A page of a tab sheet is called what its tab is called ("Weapons"), which its class never says.
	local name = mode == "part" and sheetTabName(panel)
	-- One control is called what is written on it ("Weld"), not what its window is.
	if mode == "part" and not name then name = Recipes.ControlName(panel) or headerName(panel) end
	local id = PP.Embed.Take(mode == "part" and panel or root, adopt, waiting)
	if id and name then Layout.Rename(id, 1, name) end
	return id
end

-- A line saying how a pinned panel comes back.
function Recipes.Describe(adopt)
	local r = adopt.recipe
	if adopt.always then return PP.L("recipe.always") end
	if r.kind == "class" then return PP.L("recipe.class", r.class) end
	if r.kind == "desktop" then return PP.L("recipe.desktop", PP.Sources.Title(PP.Src.Make("desktop", r.id))) end
	-- A command nobody allowed (a layout imported before commands were asked about at import) isn't
	-- run: the pin waits for its addon like one without a command.
	if r.kind == "command" and r.confirmed then
		return PP.L("recipe.command", r.args and r.command .. " " .. r.args or r.command)
	end
	return PP.L(r.kind == "session" and "recipe.session" or "recipe.watch")
end

-- What to say about a pin whose window isn't open, in a list: that it isn't, and how it comes back.
function Recipes.Status(adopt)
	if Recipes.CanOpen(adopt) then return PP.L("status.reopens") end
	return PP.L("status.waits", Recipes.AddonName(adopt.signature))
end

Recipes.IsMenuRootClass = menuRootClass
