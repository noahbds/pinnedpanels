-- How another addon's window is opened: ranking the Lua console commands that could open it,
-- learning one from the key bind the player pressed, and C-menu desktop widgets, which we open the way
-- the C menu's own icon does so they are embedded like any window.

local PP = PinnedPanels
PP.Openers = PP.Openers or {}
local Openers = PP.Openers
local Layout = PP.Layout

local MAX_COMMANDS = 10
local MAX_UPVALUES, MAX_FIELDS = PP.Config.MAX_UPVALUES, 64
local AUTO_SCORE, AUTO_MARGIN = 7, 2
local BIND_WINDOW = 2 -- seconds between pressing a bind and its window appearing
local MEMO_TIME = 5
local CHROME = PP.Compat.DFRAME_CHROME

-- Words that make a command look like an opener, and words that mean it does something else. A risky
-- command is listed for the player to choose but never suggested or learned on its own.
local OPEN_WORDS = {
	menu = 3,
	open = 3,
	gui = 2,
	panel = 2,
	window = 2,
	editor = 2,
	config = 2,
	settings = 2,
	options = 2,
	browser = 2,
	show = 1,
	toggle = 1
}
local RISKY = {
	remove = true,
	delete = true,
	reset = true,
	clear = true,
	kill = true,
	spawn = true,
	undo = true,
	save = true,
	load = true,
	reload = true,
	ban = true,
	kick = true,
	give = true,
	buy = true,
	sell = true,
	drop = true,
	admin = true,
	exec = true,
	run = true,
	close = true,
	hide = true,
	dump = true,
	debug = true,
	cleanup = true,
	restart = true,
	disconnect = true,
}
local STOP_WORDS = { the = true, ["and"] = true, ["for"] = true, with = true, your = true }
-- File names that say nothing about what the file is for.
local PLAIN_FILES = {
	init = true,
	client = true,
	shared = true,
	server = true,
	main = true,
	core = true,
	base = true,
	util = true,
	utils = true,
	helpers = true,
	frame = true,
	derma = true,
	vgui = true,
	autorun = true,
	hud = true,
	lib = true,
	library = true,
}
local NAME_SCORE = 7
-- Folders shared by many addons, which say nothing about which addon a file belongs to.
local SHARED_ROOTS = {
	["lua/autorun/"] = true,
	["lua/vgui/"] = true,
	["lua/includes/"] = true,
	["lua/entities/"] = true,
	["lua/weapons/"] = true,
	["lua/effects/"] = true,
	["lua/matproxy/"] = true,
	["lua/postprocess/"] = true
}

local fileOf = PP.Recipes.FileOf

local function rootOf(src)
	local root = src:match("^(addons/[^/]+/)") or src:match("^(gamemodes/[^/]+/)") or src:match("^(lua/[^/]+/)")
	return root and not SHARED_ROOTS[root] and root or nil
end

-- Lower-case words of a name: "wire_expression2_editor" or "Expression2EditorFrame" → expression2, editor, …
local function words(text)
	local out = {}
	if not isstring(text) then return out end
	text = text:gsub("^#", ""):gsub("([%l%d])(%u)", "%1_%2"):lower()
	for w in text:gmatch("%w+") do
		if #w >= 3 and not STOP_WORDS[w] then out[#out + 1] = w end
	end
	return out
end

local function set(list)
	local out = {}
	for _, v in ipairs(list) do out[v] = true end
	return out
end

local function isOurCommand(name)
	return name:sub(1, 13) == "pinnedpanels_"
end

-- How much a word of a command's name says "this opens something". Opener words count inside longer
-- ones too: "openmenu", "showcase".
local function openScore(word)
	local score = 0
	for open, points in pairs(OPEN_WORDS) do
		if word:find(open, 1, true) then score = score + points end
	end
	return score
end

function Openers.Risky(name)
	for _, w in ipairs(words(name)) do
		if RISKY[w] then return true end
	end
	return false
end

-- The words of a signature's file names: "lua/ulx/modules/cl/xgui_helpers.lua" → xgui, helpers. A command
-- called exactly one of them is named after the file that builds the window ("xgui"), which ties it to
-- the window even when it is registered somewhere else (through a command library, say). Words that
-- only say "this opens something" or "this is a file" don't count.
local function fileWords(sig)
	local out = {}
	for _, src in ipairs({ sig.src, sig.src2 }) do
		for _, w in ipairs(words((src:match("([^/]+)%.lua$")))) do
			if not OPEN_WORDS[w] and not PLAIN_FILES[w] then out[w] = true end
		end
	end
	return out
end

-- A command whose own variables hold a function from the window's file (or a table of them) leads to it.
-- Upvalues are read with the deprecated debug.getupvalue while it exists; without it this adds nothing.
local function upvalueEvidence(fn, src)
	if not debug.getupvalue then return 0 end
	for i = 1, MAX_UPVALUES do
		local ok, name, v = pcall(debug.getupvalue, fn, i)
		if not ok or name == nil then break end
		if isfunction(v) and fileOf(v) == src then return 6 end
		if istable(v) then
			local n = 0
			for _, f in pairs(v) do
				n = n + 1
				if n > MAX_FIELDS then break end
				if isfunction(f) and fileOf(f) == src then return 4 end
			end
		end
	end
	return 0
end

-- The Lua commands that could open a window with this signature, best first:
-- { { name, score, risky, sameFile, tied } }. Only commands related to the window count: defined in its
-- file, in its addon, or holding its functions. Their names then score for opener words and for the
-- window's title and class words. tied: something ties the command to this window and not just to its
-- addon, which is what a suggestion needs.
local memo = {}
function Openers.Commands(sig)
	local out = {}
	local src = sig.src
	if not src then return out end
	-- The picker asks again for every panel under the cursor, and this walks every console command.
	local key = table.concat({ src, sig.src2 or "", sig.title or "", sig.class or "", sig.addon or "" }, "\n")
	if memo.key == key and RealTime() - memo.at < MEMO_TIME then return memo.list end
	memo.key, memo.at, memo.list = key, RealTime(), out
	local root = rootOf(src)
	local titleWords, classWords, nameWords = set(words(sig.title)), set(words(sig.class)), fileWords(sig)
	for name, fn in pairs(concommand.GetTable()) do
		if isfunction(fn) and not isOurCommand(name) and not name:find("^[%+%-]") then
			local from = fileOf(fn)
			local score = 0
			if from == src then
				score = 6
			elseif root and rootOf(from) == root then
				score = 3
			elseif sig.addon and file.Exists(from, sig.addon) then
				score = 3
			end
			local evidence = upvalueEvidence(fn, src)
			if nameWords[name:lower()] then evidence = evidence + NAME_SCORE end
			score = score + evidence
			if score > 0 then
				local named = false
				for _, w in ipairs(words(name)) do
					score = score + openScore(w) + (titleWords[w] and 2 or 0) + (classWords[w] and 1 or 0)
					named = named or titleWords[w] or classWords[w] or false
				end
				out[#out + 1] = {
					name = name,
					score = score,
					risky = Openers.Risky(name),
					sameFile = from == src,
					tied = evidence > 0 or named
				}
			end
		end
	end
	table.sort(out, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a.name < b.name
	end)
	while #out > MAX_COMMANDS do table.remove(out) end
	return out
end

-- The command to suggest: the only safe command in the window's own file, or the best one tied to the
-- window, scoring at least AUTO_SCORE and clearly ahead of the next. When none stands out like that, the
-- best safe command there is: a pin that can be opened with a command is, by default, so the player
-- never has to find it in the right-click menu. Risky commands never qualify.
function Openers.Best(commands)
	local sure = Openers.Sure(commands)
	if sure then return sure end
	for _, c in ipairs(commands) do
		if not c.risky then return c.name end
	end
end

-- The command that stands out, or nil.
function Openers.Sure(commands)
	local inFile, only = 0, nil
	local first, second
	for _, c in ipairs(commands) do
		if not c.risky then
			if c.sameFile then inFile, only = inFile + 1, c end
			if c.tied then
				if not first then first = c elseif not second then second = c end
			end
		end
	end
	if inFile == 1 then return only.name end
	if not first or first.score < AUTO_SCORE then return nil end
	if not second or first.score - second.score >= AUTO_MARGIN then return first.name end
end

-- The command behind the bind the player pressed just now, if it is a Lua command that isn't ours or risky.
-- F-keys never reach PlayerBindPress, so those binds can't be learned.
function Openers.FromBind()
	local Input = PP.Input
	local bind = Input.lastBind
	if not bind or RealTime() - (Input.lastBindTime or 0) > BIND_WINDOW then return nil end
	local command, args = bind:match("^%s*([^%s;]+)%s*([^;]*)")
	if not command then return nil end
	command, args = command:lower(), string.Trim(args)
	if command:find("^[%+%-]") or isOurCommand(command) or Openers.Risky(command)
		or not isfunction(concommand.GetTable()[command]) then
		return nil
	end
	return { kind = "command", command = command, args = args ~= "" and args or nil, confirmed = true }
end

-- ── C-menu desktop widgets ────────────────────────────

-- The widget a window is: one we opened, or a child of the C menu with its list entry's title (the C
-- menu titles each window so). An addon's own window can carry the same title, so the parent counts.
function Openers.DesktopId(panel)
	if panel.ppDesktop then return panel.ppDesktop end
	if not IsValid(g_ContextMenu) or panel:GetParent() ~= g_ContextMenu then return nil end
	if not isfunction(panel.GetTitle) then return nil end
	local ok, title = pcall(panel.GetTitle, panel) -- a widget's own GetTitle can error
	if not ok or not isstring(title) or title == "" then return nil end
	for _, sourceEntry in ipairs(PP.Sources.natives) do
		if sourceEntry.kind == "desktop" and sourceEntry.text == title then return sourceEntry.name end
	end
end

-- Where a widget's window can appear: beside other windows, or in the C menu.
local function desktopWindowParents()
	local out = vgui.GetWorldPanel():GetChildren()
	if IsValid(g_ContextMenu) then
		for _, p in ipairs(g_ContextMenu:GetChildren()) do out[#out + 1] = p end
	end
	return out
end

-- Whether a widget's init put something in the frame it was given. Most don't.
local function filled(frame)
	if not IsValid(frame) or frame:IsMarkedForDeletion() or not frame:IsVisible() then return false end
	local chrome = {}
	for _, k in ipairs(CHROME) do
		if IsValid(frame[k]) then chrome[frame[k]] = true end
	end
	for _, c in ipairs(frame:GetChildren()) do
		if not chrome[c] then return true end
	end
	return false
end
Openers.Filled = filled

-- Opens a widget as the C menu's icon does: a DFrame in the C menu, sized and titled from its entry and
-- handed to its init, under ProtectedCall. The icon argument is a stand-in holding the window.
-- Returns the widget's window. Most widgets only launch their addon's own window and leave the frame
-- empty or remove it: then that window is returned, with true, if exactly one appeared. One that
-- opens a frame later (through a console command, say) returns nothing.
function Openers.OpenDesktop(id)
	local w = list.Get("DesktopWindows")[id]
	if not (istable(w) and isfunction(w.init)) then return nil end
	local before = {}
	for _, p in ipairs(desktopWindowParents()) do before[p] = true end
	local frame = vgui.Create("DFrame", IsValid(g_ContextMenu) and g_ContextMenu or nil)
	frame.ppDesktop = id
	frame:SetSize(tonumber(w.width) or 400, tonumber(w.height) or 400)
	frame:SetTitle(isstring(w.title) and w.title or id)
	frame:Center()
	ProtectedCall(function() w.init({ Window = frame }, frame) end)
	if filled(frame) then return frame end
	if IsValid(frame) then frame:Remove() end
	local launched
	for _, p in ipairs(desktopWindowParents()) do
		if not before[p] and p ~= frame and not PP.Recipes.Refusal(p, p) then
			if launched then return nil end
			launched = p
		end
	end
	return launched, launched ~= nil
end

function Openers.CanOpenDesktop(id)
	local w = list.Get("DesktopWindows")[id]
	return istable(w) and isfunction(w.init)
end

-- The window and tab that already hold a widget, if it is pinned.
function Openers.FindDesktop(id)
	for _, record in ipairs(Layout.Windows()) do
		for i, tab in ipairs(record.tabs) do
			if tab.adopt and tab.adopt.recipe.kind == "desktop" and tab.adopt.recipe.id == id then return record, i end
		end
	end
end

local LAUNCH_TIMER, LAUNCH_LOOK, LAUNCH_LOOKS = "PinnedPanels.Launch.", 0.15, 14 -- two seconds in all

-- Pins a widget from the hub or the palette: its window again if it is pinned, else a new one embedded.
-- A window the widget launched is pinned waiting and caught once it has settled. Returns the
-- window id.
function Openers.PinDesktop(id)
	local record, i = Openers.FindDesktop(id)
	if record then
		if not PP.Recipes.IsLive(record, record.tabs[i]) then PP.Recipes.Open(record, record.tabs[i]) end
		PP.Desktop.RestoreAndFront(record.id)
		Layout.Activate(record.id, i)
		return record.id
	end
	local before = {}
	for _, p in ipairs(desktopWindowParents()) do before[p] = true end
	local frame, launched = Openers.OpenDesktop(id)
	if frame then return PP.Recipes.Take(frame, frame, "embed", { kind = "desktop", id = id }, launched) end
	-- Nothing to take yet: the widget opens its window a moment later (through a command, say), or it
	-- opened several. Telling the player to "pin that window with the picker" handed them our work:
	-- the window is waited for a little, and the newest one that came is pinned in the widget's place.
	-- Each launch has its own candidate: two widgets launched together don't take each other's window.
	local tries, candidate = 0, nil
	timer.Create(LAUNCH_TIMER .. id, LAUNCH_LOOK, LAUNCH_LOOKS, function()
		tries = tries + 1
		local found
		for _, p in ipairs(desktopWindowParents()) do
			if not before[p] and PP.Util.Drawn(p) and not PP.Recipes.Refusal(p, p) then found = p end
		end
		-- Taken on the look after it is first seen, so it has stopped opening; on the last look
		-- there is no next one, and it is taken as it is.
		if found and (found == candidate or tries >= LAUNCH_LOOKS) then
			timer.Remove(LAUNCH_TIMER .. id)
			if not Openers.FindDesktop(id) then
				PP.Recipes.Take(found, found, "embed",
					{ kind = "desktop", id = id })
			end
		elseif found then
			candidate = found
		elseif tries >= LAUNCH_LOOKS then
			PP.Notify("hint", PP.L("desktop.nothing", PP.Sources.Title(PP.Src.Make("desktop", id))))
		end
	end)
	return nil
end
