-- Pins that wait for their window (another addon's panel that isn't open): the waiting list, catching
-- a window when it appears, opening it ourselves when we know how, and reopening at join. What a
-- window is and whether it matches a pin is recipes.lua's.

local PP = PinnedPanels
local Recipes = PP.Recipes
local Layout, Desktop = PP.Layout, PP.Desktop

local CATCH_TIMER, CATCH_INTERVAL, HUD_EVERY = "PinnedPanels.Catch", 0.5, 2
local OPEN_GRACE = 3 -- seconds in which a window we opened ourselves is expected
local menuRootClass = Recipes.IsMenuRootClass

-- ── Waiting and catching ────────────────────────────

-- Whether tab (of window rec) has its panel now.
function Recipes.IsLive(record, tab)
	return PP.Embed.live[tab.src] ~= nil
end

-- Adopted tabs waiting for their panel, once the desktop knows which windows are held. Hidden windows
-- don't wait: their panels stay the addon's.
function Recipes.Waiting()
	local out = {}
	if not Desktop.ready then return out end
	for _, record in ipairs(Layout.Windows()) do
		if not Desktop.heldBack[record.id] then
			for i, tab in ipairs(record.tabs) do
				if tab.adopt
					and not Recipes.IsLive(record, tab) then out[#out + 1] = { rec = record, index = i, tab = tab } end
			end
		end
	end
	return out
end

-- Whether file is of the window signed sig, or of the same addon.
local function sameMaker(sig, file)
	if sig.src == file or sig.src2 == file then return true end
	return sig.addon ~= nil and Recipes.Addon(file) == sig.addon
end

Recipes.SameMaker = sameMaker

-- Whether a window we hold now was made by file or by its addon: a screen clicker asked for from there
-- is asked for one of our windows (Input).
local function windowHeldFrom(file)
	for _, record in ipairs(Layout.Windows()) do
		for _, tab in ipairs(record.tabs) do
			if tab.adopt and Recipes.IsLive(record, tab) and sameMaker(tab.adopt.signature, file) then return true end
		end
	end
	return false
end
PP.Input.SetClickerOwnerCheck(windowHeldFrom)

-- The window signed sig is being taken. If it is its addon that turned the screen clicker on, to show a
-- cursor for it, the clicker stops being someone else's: left on, it would keep every window taking
-- the mouse with cursor mode off, for as long as the window is pinned. Returns whether it was.
function Recipes.TakeClicker(sig)
	local by = PP.Input.foreignClicker and PP.Input.foreignClickerBy
	if not by or not sameMaker(sig, by) then return false end
	PP.Input.DropForeignClicker()
	return true
end

-- Gives a caught window to its waiting tab, which takes it whole or the part at its path; opened means
-- the player just opened it. Only a window that showed a cursor brings it (a popup, or one whose addon
-- turned the screen clicker on): a frame that is always there doesn't.
function Recipes.Attach(waitingTab, panel, opened)
	local mode = waitingTab.tab.adopt.mode
	local clicker = Recipes.TakeClicker(waitingTab.tab.adopt.signature)
	local cursor = opened and panel:IsVisible() and (clicker or (panel:IsPopup() and panel:IsMouseInputEnabled()))
		and not PP.Input.cursorMode
	if cursor then PP.Input.SetCursorMode(true) end
	if mode == "part" then
		local root = panel
		panel = Recipes.FollowPath(root, waitingTab.tab.adopt.signature.path)
		-- Already in another pin: what stands at its place is that pin's placeholder.
		if not IsValid(panel) or panel.ppPlaceholder or Recipes.Owner(panel) then return false end
		-- A path saved the old way (without n) is written again as it is kept now. Migration: can go
		-- after 2027-06.
		if waitingTab.index and not waitingTab.tab.adopt.signature.path[1].n then
			local sig = table.Copy(waitingTab.tab.adopt.signature)
			sig.path = Recipes.Path(root, panel) or sig.path
			Layout.SetAdopt(waitingTab.rec.id, waitingTab.index, { signature = sig })
		end
	end
	if not IsValid(panel) then return false end
	PP.Embed.Attach(waitingTab.tab.src, panel, mode)
	PP.Embed.live[waitingTab.tab.src].cursor = cursor or nil -- the window brought the cursor: closing it takes it back
	-- The player just opened it: it shows, in front, where it would have.
	if opened and waitingTab.index then
		Layout.Activate(waitingTab.rec.id, waitingTab.index)
		PP.Embed.KeepInFront(waitingTab.rec.id)
	end
	return true
end

-- ── Catching ────────────────────────────────────────────────
-- What Catch remembers between its looks, in five tables:
--   lookedAt       panels already signed, while the set of waiting tabs stays the same;
--   lastSize       each panel's size and alpha at the last look, to tell when it has stopped opening;
--   presentAtWake  panels already on screen when a tab started waiting (not opened by the player);
--   waitingSources the sources that were waiting at the last Wake, to tell when a new one starts;
--   openedByUs     window id -> until when a window appearing for it is one we opened ourselves.

-- Top-level panels already looked at, so each is signed once while the waiting set stays the same.
local lookedAt = setmetatable({}, { __mode = "k" })
-- A window is taken once it has stopped opening: the same size and alpha on two ticks running.
-- Taken while it animates, it would keep the size and alpha of that moment.
local lastSize = setmetatable({}, { __mode = "k" })
local function settled(p)
	local w, h, a = p:GetWide(), p:GetTall(), p:GetAlpha()
	local s = lastSize[p]
	if s and s[1] == w and s[2] == h and s[3] == a then return true end
	lastSize[p] = { w, h, a }
	return false
end
-- Windows that were already on screen when a tab started waiting (at join, after a reload, given back):
-- caught like any other, but the player didn't just open them, so they don't bring the cursor or come
-- to the front. Noted the moment a tab starts waiting: by the first look, half a second later, a
-- window opened in between would count as one of them.
local presentAtWake = setmetatable({}, { __mode = "k" })

-- A window given back while it is still open (its part was taken back, its tab reloaded) is looked at
-- again: it was marked as seen when it was caught.
function Recipes.Forget(panel)
	lookedAt[panel] = nil
	presentAtWake[panel] = true
end

local ticks = 0
-- Window id -> RealTime until which a window appearing for it is the one we opened (not the player).
local openedByUs = {}

-- Takes a window that looks like a pin's but not surely (its file agrees, its title or what is in it
-- doesn't) when it is the only window on screen that could be that pin's, and the pin learns what it
-- looks like now, so it is sure next time; with two candidates it is left for its addon to settle.
-- Said in one line, since a wrong take is undone by unpinning.
local function takeIfOnlyCandidate(waitingTab, panel, candidateSignature, tops, opened)
	local adoptRecord = waitingTab.tab.adopt
	for _, other in ipairs(tops) do
		if other ~= panel and IsValid(other) and other:IsVisible() and not Recipes.Refusal(other, other)
			and Recipes.Match(adoptRecord.signature, Recipes.Signature(other)) then
			return false
		end
	end
	local was = Recipes.PinTitle(adoptRecord)
	-- Attached first: a part whose path leads to a placeholder is refused, and the pin must then keep
	-- the signature it had, not the candidate's.
	if not Recipes.Attach(waitingTab, panel, opened) then return false end
	candidateSignature.path = waitingTab.tab.adopt.signature.path
	Layout.SetAdopt(waitingTab.rec.id, waitingTab.index, { signature = candidateSignature })
	local now = Recipes.PinTitle(waitingTab.tab.adopt)
	if now ~= was then notification.AddLegacy(PP.L("adopt.took", now, was), NOTIFY_GENERIC, 8) end
	return true
end

-- A waiting window the player just opened teaches its pin the command that opened it, so we
-- can open it ourselves next time: the command it was seen being opened by, else the bind just pressed,
-- else a command of its addon run a moment ago. Only pins that had no opener learn; a known one is kept.
local function learnOpener(waitingTab, panel)
	if waitingTab.tab.adopt.recipe.kind ~= "watch" then return end
	local recipe = PP.Trace.Of(panel) or PP.Openers.FromBind() or PP.Trace.Recent(waitingTab.tab.adopt.signature)
	if not recipe then return end
	Layout.SetAdopt(waitingTab.rec.id, waitingTab.index, { recipe = recipe })
	notification.AddLegacy(PP.L("adopt.learned", Recipes.PinTitle(waitingTab.tab.adopt),
		Recipes.Describe({ recipe = recipe })), NOTIFY_GENERIC, 6)
end

-- The waiting tabs window p could go to, best match first. partsOnly: p can't be taken whole (the
-- spawn or context menu), only parts of it.
local function matchingPins(p, candidateSignature, waiting, partsOnly)
	local matches = {}
	for _, waitingTab in ipairs(waiting) do
		local adoptRecord = waitingTab.tab.adopt
		local fits = adoptRecord.mode ~= "part" or Recipes.FollowPath(p, adoptRecord.signature.path) ~= nil
		local score, strong = Recipes.Match(adoptRecord.signature, candidateSignature)
		if score and fits and (adoptRecord.mode == "part" or not partsOnly) then
			matches[#matches + 1] = { waitingTab = waitingTab, score = score, strong = strong }
		end
	end
	table.sort(matches, function(a, b) return a.score > b.score end)
	return matches
end

-- Gives window p to the pins that take it. A window goes whole to the one pin it matches best. Parts
-- don't compete: every pin that is a part of this window gets its own (the creation menu and the tool
-- menu are two parts of the one spawn menu). menu: p is the spawn menu or the C menu.
local function giveToPins(matches, p, candidateSignature, list, menu)
	local best = matches[1]
	local takers = { best }
	if best.waitingTab.tab.adopt.mode == "part" then
		takers = {}
		for _, match in ipairs(matches) do
			if match.waitingTab.tab.adopt.mode == "part" then takers[#takers + 1] = match end
		end
	end
	for _, match in ipairs(takers) do
		local waitingTab = match.waitingTab
		local ours = (openedByUs[waitingTab.rec.id] or 0) > RealTime()
		local opened = not ours and not presentAtWake[p] and p:IsVisible()
		-- A pin saved with "make another spawn menu" as its way back never had one.
		local recipe = waitingTab.tab.adopt.recipe
		if recipe.kind == "class" and menuRootClass(recipe.class) then
			Layout.SetAdopt(waitingTab.rec.id, waitingTab.index, { recipe = { kind = "watch" } })
		end
		-- A part of the spawn menu or the C menu is never a question: there is one of each, its file
		-- agreed and the part's path leads somewhere. What else is in the menu says nothing (pinned
		-- while another part was out, it "looks different" once both are back).
		if match.strong or (menu and waitingTab.tab.adopt.mode == "part") then
			Recipes.Attach(waitingTab, p, opened)
			if opened then learnOpener(waitingTab, p) end
		else
			takeIfOnlyCandidate(waitingTab, p, candidateSignature, list, opened)
		end
	end
end

-- Looks at top-level panels not seen yet and gives each one to the waiting tab it matches best.
function Recipes.Catch()
	local waiting = Recipes.Waiting()
	if #waiting == 0 then
		timer.Remove(CATCH_TIMER)
		return
	end
	ticks = ticks + 1
	local hud, desktop = false, false
	for _, waitingTab in ipairs(waiting) do
		-- A widget's window is in the C menu, looked at below: it doesn't need the scan of every panel.
		local signature = waitingTab.tab.adopt.signature
		if signature.desktop then desktop = true elseif signature.hud then hud = true end
	end
	local list = hud and ticks % HUD_EVERY == 0 and Recipes.TopLevels() or vgui.GetWorldPanel():GetChildren()
	-- Desktop widgets' windows are children of the C menu.
	if desktop and IsValid(g_ContextMenu) then
		for _, p in ipairs(g_ContextMenu:GetChildren()) do list[#list + 1] = p end
	end
	-- Newest first: of two windows that match, the one just opened is the one the player wants.
	for n = #list, 1, -1 do
		local p = list[n]
		-- The spawn menu and the C menu are there while hidden: their parts are taken without anyone
		-- having to open them first.
		local menu = IsValid(p) and Recipes.IsMenuRoot(p)
		-- A window seen hidden is no longer "on screen since the wait began": many addons hide their
		-- window and show the same one again, and shown again it was opened by the player.
		if IsValid(p) and not menu and not p:IsVisible() then
			presentAtWake[p], lookedAt[p] = nil, nil
		end
		local ready = IsValid(p) and (menu or (p:IsVisible() and p:GetAlpha() > 0 and settled(p)))
		-- The spawn and context menus can't be taken whole, but a part of them can.
		local refusal = ready and not lookedAt[p] and Recipes.Refusal(p, p)
		if ready and not lookedAt[p] then
			lookedAt[p] = true
			local partsOnly = refusal == "refuse.root"
			if not refusal or partsOnly then
				local candidateSignature = Recipes.Signature(p)
				local matches = matchingPins(p, candidateSignature, waiting, partsOnly)
				if matches[1] then
					giveToPins(matches, p, candidateSignature, list, menu)
					waiting = Recipes.Waiting()
					if #waiting == 0 then return end
				end
			end
		end
	end
end


-- Starts catching when something waits (polling, not OnChildAdded). Everything open is looked at
-- again only when a tab waits that didn't before: signing every window on every layout change is the
-- costliest thing we do.
local waitingSources = {}
function Recipes.StartCatching()
	local now, fresh = {}, false
	for _, waitingTab in ipairs(Recipes.Waiting()) do
		now[waitingTab.tab.src] = true
		fresh = fresh or not waitingSources[waitingTab.tab.src]
	end
	waitingSources = now
	if fresh then
		lookedAt = setmetatable({}, { __mode = "k" })
		for _, p in ipairs(Recipes.TopLevels()) do presentAtWake[p] = true end
		if IsValid(g_ContextMenu) then
			for _, p in ipairs(g_ContextMenu:GetChildren()) do presentAtWake[p] = true end
		end
	end
	-- Through the table, so the timer runs this file's Catch and not the one it was made with.
	if not timer.Exists(CATCH_TIMER) then timer.Create(CATCH_TIMER, CATCH_INTERVAL, 0,
		function() Recipes.Catch() end) end
end

-- A timer left running by an earlier load of this file (a pin was still waiting when the addon was
-- reloaded) would go on calling that load's Catch, which knows nothing of what this one opens.
timer.Remove(CATCH_TIMER)

-- ── Opening ─────────────────────────────────────────────────

-- Whether a waiting panel can be opened by us: a registered class, a desktop widget, or a command the player
-- allowed and that exists now. Commands from an imported layout wait for the player.
function Recipes.CanOpen(adopt)
	local r = adopt.recipe
	if r.kind == "class" then return vgui.GetControlTable(r.class) ~= nil and not menuRootClass(r.class) end
	if r.kind == "desktop" then return PP.Openers.CanOpenDesktop(r.id) end
	return r.kind == "command" and r.confirmed == true and concommand.GetTable()[r.command] ~= nil
end

-- Runs a waiting tab's opener, the only foreign code we call besides builders, and only from a
-- click. A class panel or a desktop widget is taken at once; a command's window is caught when it
-- appears.
function Recipes.Open(record, tab)
	if Recipes.IsLive(record, tab) or not Recipes.CanOpen(tab.adopt) then return end
	local r = tab.adopt.recipe
	Recipes.StartCatching()
	-- Its window may be open already and only not taken yet (a pin made a moment ago, from the Seen
	-- page say): it is taken, not opened, since many commands close the window when it is open ("xgui").
	-- Two looks, because a window is taken on the second one that finds it unchanged.
	Recipes.Catch()
	Recipes.Catch()
	record = Layout.Get(record.id)
	if not record or Recipes.IsLive(record, tab) then return end
	openedByUs[record.id] = RealTime() + OPEN_GRACE
	if r.kind == "desktop" then
		-- A window the widget launched is caught like any other, once it has settled.
		local panel, launched = PP.Openers.OpenDesktop(r.id)
		if panel and not launched then Recipes.Attach({ rec = record, tab = tab }, panel) end
	elseif r.kind == "class" then
		local panel
		ProtectedCall(function() panel = vgui.Create(r.class) end)
		if not IsValid(panel) then return end
		-- A class that only makes a bare frame (a UI library's, filled by whoever uses it) isn't the
		-- window: it would sit in the tab empty. The pin goes back to what does open it.
		if not PP.Openers.Filled(panel) then
			panel:Remove()
			openedByUs[record.id] = nil
			local best = PP.Openers.Best(PP.Openers.Commands(tab.adopt.signature))
			local recipe = best and { kind = "command", command = best, confirmed = true } or { kind = "watch" }
			for i, other in ipairs(record.tabs) do
				if other == tab then Layout.SetAdopt(record.id, i, { recipe = recipe }) end
			end
			notification.AddLegacy(PP.L("recipe.class_empty", Recipes.PinTitle(tab.adopt),
				Recipes.Describe({ recipe = recipe })), NOTIFY_HINT, 10)
			return
		end
		if tab.adopt.signature.popup then panel:MakePopup() end
		Recipes.Attach({ rec = record, tab = tab }, panel)
	else
		ProtectedCall(function() concommand.Run(LocalPlayer(), r.command, r.args and Recipes.SplitArgs(r.args) or {},
			r.args or "") end)
	end
	Recipes.Hurry()
end

-- A command's arguments as the console splits them: on spaces, except inside double quotes.
function Recipes.SplitArgs(text)
	local args = {}
	local i, n = 1, #text
	while i <= n do
		local c = text:sub(i, i)
		if c:match("%s") then
			i = i + 1
		elseif c == '"' then
			local close = text:find('"', i + 1, true) or n + 1
			args[#args + 1] = text:sub(i + 1, close - 1)
			i = close + 1
		else
			local stop = text:find('[%s"]', i) or n + 1
			args[#args + 1] = text:sub(i, stop - 1)
			i = stop
		end
	end
	return args
end

-- A window we just asked for is looked for twenty times a second for as long as it is expected, not
-- twice: caught on the half second, and then only once it had looked the same on two looks running,
-- it sat on screen for up to a second and a half before it went into its pin.
local FAST_TIMER, FAST_INTERVAL = "PinnedPanels.CatchFast", 0.05
function Recipes.Hurry()
	timer.Create(FAST_TIMER, FAST_INTERVAL, math.ceil(OPEN_GRACE / FAST_INTERVAL), function()
		if #Recipes.Waiting() == 0 then return timer.Remove(FAST_TIMER) end
		Recipes.Catch()
	end)
end

hook.Add("PinnedPanelsChanged", "PinnedPanels.Recipes", function(kind)
	if kind == "windows" or kind == "tabs" then Recipes.StartCatching() end
end)
hook.Add("PinnedPanelsHeldChanged", "PinnedPanels.Recipes", Recipes.StartCatching)

-- ── Reopening at join ─────────────────────────────────

-- Five seconds, not sooner: tried at two, XGUI wasn't ready for its own command on a real join. It
-- showed nothing, and left the screen clicker it turns on for its window switched on.
local AUTO_TIMER, AUTO_DELAY, AUTO_GRACE, AUTO_RETRY, AUTO_STRIKES = "PinnedPanels.AutoOpen", 5, 6, 2, 2
-- Whether a pin is reopened at join: one that comes back with a command the player allowed, unless
-- the player turned that off (or it stopped working).
function Recipes.AutoOpens(adopt)
	return adopt.autoOpen ~= false and adopt.recipe.kind == "command" and adopt.recipe.confirmed == true
end

-- The one case where an opener runs without a click: a pin's allowed command, at join.
-- Once per session, a few seconds after the player is in the game, when the other addons have loaded
-- (the catalogue is ready much earlier, on the loading screen). A pin whose window doesn't come back
-- on AUTO_STRIKES joins running stops being reopened, and says so.
local function autoOpen()
	-- Not in the game yet: the opener would run against a player that doesn't exist.
	if not Desktop.ready or not IsValid(LocalPlayer()) then
		return timer.Create(AUTO_TIMER, AUTO_RETRY, 1, autoOpen)
	end
	local tried = {}
	for _, waitingTab in ipairs(Recipes.Waiting()) do
		local adoptRecord = waitingTab.tab.adopt
		if Recipes.AutoOpens(adoptRecord) and Recipes.CanOpen(adoptRecord) then
			Recipes.Open(waitingTab.rec, waitingTab.tab)
			tried[#tried + 1] = waitingTab
		end
	end
	if #tried == 0 then return end
	timer.Create(AUTO_TIMER, AUTO_GRACE, 1, function()
		for _, waitingTab in ipairs(tried) do
			-- Found again by its source: an undo, an import or a reload in the meantime made new tables.
			local record, index = Layout.Find(waitingTab.tab.src)
			waitingTab.tab, waitingTab.index = record and record.tabs[index], index
			if record and waitingTab.tab.adopt then
				local back = Recipes.IsLive(record, waitingTab.tab)
				-- A command that opened nothing may still have turned the screen clicker on for the window
				-- it meant to show: that cursor is nobody's now, and goes.
				if not back then Recipes.TakeClicker(waitingTab.tab.adopt.signature) end
				local fails = not back and (waitingTab.tab.adopt.autoFails or 0) + 1 or nil
				if fails and fails >= AUTO_STRIKES then
					Layout.SetAdopt(record.id, waitingTab.index, { autoOpen = false, autoFails = 0 })
					notification.AddLegacy(PP.L("auto.failed", Recipes.PinTitle(waitingTab.tab.adopt),
						waitingTab.tab.adopt.recipe.command), NOTIFY_HINT, 10)
				elseif fails ~= waitingTab.tab.adopt.autoFails then
					Layout.SetAdopt(record.id, waitingTab.index, { autoFails = fails or 0 })
				end
			end
		end
	end)
end
Recipes.AutoOpen = autoOpen

-- Loaded into a session that is already under way (a reload): that isn't a join.
if Desktop.ready and IsValid(LocalPlayer()) then Recipes.joined = true end

local function joined()
	if Recipes.joined then return end
	Recipes.joined = true
	timer.Create(AUTO_TIMER, AUTO_DELAY, 1, autoOpen)
end
Recipes.Joined = joined

-- On join, windows already open are caught; the rest wait for the player to open them (an opener is
-- another addon's code, and only a click runs it), or are reopened by their command.
hook.Add("PinnedPanelsCatalogChanged", "PinnedPanels.Recipes", Recipes.StartCatching)
hook.Add("InitPostEntity", "PinnedPanels.Recipes", joined)

-- Reloaded on its own while pins wait: the timer removed above starts again.
if Desktop.ready then Recipes.StartCatching() end
