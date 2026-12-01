-- Keys for the focused pinned window (the last one clicked), while there is a cursor to use it with:
--   Ctrl+F                      shows the window's filter bar and types into it
--   Ctrl+Tab, Ctrl+Shift+Tab    next and previous tab
--   Ctrl+1 … Ctrl+9             that tab
--   Esc, while typing in a pinned window: stops typing, instead of opening the game menu
-- A tab switched to from the keyboard gets back the text field it was typing in. Turned off as a whole
-- by the windowKeys setting.

local PP = PinnedPanels
PP.WindowKeys = PP.WindowKeys or {}
local WindowKeys = PP.WindowKeys
local Layout, Input, Desktop, Settings = PP.Layout, PP.Input, PP.Desktop, PP.Settings

-- key → what it does with Ctrl held. KEY_1 … KEY_9 follow each other in the enum.
local CTRL_KEYS = { [KEY_F] = "search", [KEY_TAB] = "cycle" }
for i = 1, 9 do CTRL_KEYS[KEY_1 + i - 1] = i end

local REFOCUS_TRIES = 10 -- frames to wait for a switched-to tab to be built

-- Whether the keyboard is in a text field of something that isn't this window (the chat, another
-- addon's window): its keys are its own then.
local function typingElsewhere(windowPanel)
	local focus = vgui.GetKeyboardFocus()
	return IsValid(focus) and focus:GetClassName() == "TextEntry"
		and focus ~= windowPanel and not focus:HasParent(windowPanel)
end

-- The window the keys act on, or nil.
function WindowKeys.Target()
	if not Settings.Get("windowKeys") or not Input.Interactive() then return end
	if gui.IsGameUIVisible() or gui.IsConsoleVisible() then return end
	local id = Desktop.focused
	local windowPanel = id and Desktop.PanelOf(id)
	if not windowPanel or not windowPanel:IsVisible() or typingElsewhere(windowPanel) then return end
	return id, windowPanel
end

-- Puts the keyboard in a field of a window: the window has to take the keyboard first.
local function focusField(windowPanel, field)
	windowPanel:SetKeyboardInputEnabled(true)
	field:RequestFocus()
end

-- Once the tab src of the window is built, its remembered field gets the keyboard back.
local function refocusSoon(windowPanel, src)
	timer.Create("PinnedPanels.WindowKeys.Refocus", 0, REFOCUS_TRIES, function()
		local host = IsValid(windowPanel) and windowPanel.hosts[src]
		if not host then return end
		timer.Remove("PinnedPanels.WindowKeys.Refocus")
		local field = host.focusOn
		if IsValid(field) and field:IsVisible() then focusField(windowPanel, field) end
	end)
end

function WindowKeys.Search(id, windowPanel)
	local record = Layout.Get(id)
	if not record.filterBar then
		Layout.SetFilterBar(id, true)
		Layout.FlushChanges()
	end
	local host = windowPanel:ShownHost()
	if IsValid(host) and IsValid(host.filter) and host.filter:IsVisible() then
		focusField(windowPanel, host.filter)
		host.filter:SelectAllText()
	end
end

-- To tab i, or by step (+1 / -1) around the strip.
function WindowKeys.ShowTab(id, windowPanel, i, step)
	local record = Layout.Get(id)
	local n = #record.tabs
	if step then i = (record.active - 1 + step) % n + 1 end
	if not record.tabs[i] or not Layout.Activate(id, i) then return end
	Layout.FlushChanges()
	refocusSoon(windowPanel, record.tabs[i].src)
end

local function run(what, id, windowPanel)
	if what == "search" then
		WindowKeys.Search(id, windowPanel)
	elseif what == "cycle" then
		WindowKeys.ShowTab(id, windowPanel, nil, Input.ShiftHeld() and -1 or 1)
	else
		WindowKeys.ShowTab(id, windowPanel, what)
	end
end

-- Ctrl and the key, pressed while a window is the target. Polled, like the other keys: a field with the
-- keyboard gets no key events of ours, and the game binds of these keys are only stopped while they act.
local held = {}
local typingIn -- the window whose text field had the keyboard last frame, and that field

Input.EachFrame("PinnedPanels.WindowKeys", function()
	local ctrl = Input.CtrlHeld()
	for key, what in pairs(CTRL_KEYS) do
		local down = ctrl and input.IsKeyDown(key)
		if down and not held[key] then
			held[key] = true
			local id, windowPanel = WindowKeys.Target()
			if id then run(what, id, windowPanel) end
		elseif not down then
			held[key] = nil
		end
	end

	-- Esc in a text field opens the game menu: when it opens while one of ours was typing, it is closed
	-- again and the field lets the keyboard go.
	if gui.IsGameUIVisible() then
		if typingIn and Settings.Get("windowKeys") and IsValid(typingIn.field) then
			gui.HideGameUI()
			typingIn.field:KillFocus()
			if IsValid(typingIn.window) then typingIn.window:SetKeyboardInputEnabled(false) end
		end
		typingIn = nil
		return
	end
	local focus = vgui.GetKeyboardFocus()
	typingIn = nil
	if IsValid(focus) and focus:GetClassName() == "TextEntry" then
		for _, windowPanel in pairs(Desktop.panels) do
			if IsValid(windowPanel) and focus:HasParent(windowPanel) then
				typingIn = { window = windowPanel, field = focus }
				break
			end
		end
	end
end)

-- Their game binds (duck is Ctrl's, so it isn't one of them) don't run while the keys act on a window.
hook.Add("PlayerBindPress", "PinnedPanels.WindowKeys", function(_, _, pressed, code)
	if pressed and code and CTRL_KEYS[code] and Input.CtrlHeld() and WindowKeys.Target() then return true end
end)

-- Each tab remembers the last text field in it that got the keyboard.
hook.Add("OnTextEntryGetFocus", "PinnedPanels.WindowKeys", function(field)
	for _, windowPanel in pairs(Desktop.panels) do
		if IsValid(windowPanel) and field:HasParent(windowPanel) then
			for _, host in pairs(windowPanel.hosts) do
				if field:HasParent(host) then
					host.focusOn = field
					return
				end
			end
		end
	end
end)
