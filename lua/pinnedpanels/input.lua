-- The one input dispatcher: the addon's only Think hook (others join it through Input.EachFrame)
-- and key polling with repeat, cursor
-- ownership, bind and movement suppression, and keyboard input for windows while one of their text
-- entries has focus.

local PP = PinnedPanels
PP.Input = PP.Input or {}
local Input = PP.Input

-- Cursor state survives pinnedpanels_reload so the screen clicker never gets out of step.
Input.reasons = Input.reasons or {}
Input.clickerOn = Input.clickerOn or false
Input.cursorMode = Input.cursorMode or false

-- Key bindings and per-frame work survive a reload of this file too: whoever registered them isn't
-- reloaded with it.
Input.binds = Input.binds or {}
Input.frames = Input.frames or {}
local binds = Input.binds -- id -> { key, press, release, repeating }
local watched = {}        -- key -> true
for _, binding in pairs(binds) do watched[binding.key] = true end
local keysDown = {}       -- key -> true when its press fired, false when it was already down during a gate
local nextRepeat = {}     -- key -> RealTime of its next repeat, while held with a repeating binding
local chatOpen, spawnOpen, contextOpen, altHeld = false, false, false, false
local cursorShown = false -- something that isn't ours shows a cursor
local cursorSeen = false  -- a cursor shows at all, ours included
local nextCursorLook = 0
local CURSOR_LOOK = 0.2

-- gui.EnableScreenClicker can't be asked whether it is on, so calls by others are noted on their way
-- through. Ours go to the real one.
-- A wrapper installed by a load from before PP.detours existed is taken over, not wrapped again.
if Input.rawClicker and not PP.detours["gui.EnableScreenClicker"] then
	PP.detours["gui.EnableScreenClicker"] = { wrapper = gui.EnableScreenClicker, raw = Input.rawClicker }
end
Input.rawClicker = nil

local rawClicker -- the engine's gui.EnableScreenClicker, set below
local function noteClicker(on)
	on = on == true
	local info = debug.getinfo(2, "S")
	local by = info and info.short_src
	-- From an addon whose window is pinned (XGUI turns it on when it shows and off only when it hides):
	-- its window is ours to show a cursor for, so the call turns cursor mode on or off instead, and the
	-- cursor key still decides.
	if by and Input.clickerHeld and Input.clickerHeld(by) then
		if on and not Input.cursorMode then
			Input.SetCursorMode(true)
			Input.broughtClicker = true
		elseif not on and Input.broughtClicker then
			Input.SetCursorMode(false)
		end
		return
	end
	Input.foreignClicker, Input.foreignClickerBy = on, on and by or nil
	return rawClicker(on)
end

-- The engine's own; every call of ours goes straight to it.
rawClicker = PP.Util.InstallDetour(gui, "EnableScreenClicker", "gui.EnableScreenClicker", function()
	return noteClicker
end)

-- check(file) says whether a window made by that file is pinned now: then its screen clicker calls
-- are ours to answer. Set by catch.lua, which knows the pinned windows.
function Input.SetClickerOwnerCheck(check)
	Input.clickerHeld = check
end

-- The screen clicker someone else turned on is no longer theirs: their window was just pinned. It goes
-- off unless a reason of ours wants it.
function Input.DropForeignClicker()
	if not Input.foreignClicker then return end
	Input.foreignClicker, Input.foreignClickerBy = false, nil
	if not Input.clickerOn then
		RememberCursorPosition()
		rawClicker(false)
	end
	nextCursorLook = 0
end

local frames = Input.frames -- id -> function called every frame (Input.EachFrame)

-- Held keys repeat after a delay, on real time so pause and host_timescale don't matter.
local REPEAT_DELAY, REPEAT_INTERVAL = 0.35, 0.055

local function inputChanged()
	hook.Run("PinnedPanelsInputChanged")
end

-- An addon that replaces the spawn menu (FreSpawnmenu) can return a value from OnSpawnMenuOpen, and
-- hook.Run stops at the first hook that does: ours never hear the menu open, and our windows neither
-- take the mouse nor come over it. So the spawn menu key is watched too: held, and no hook said the
-- menu opened, it is open; let go, it is closed again. Looked at every SPAWN_KEY_LOOK seconds.
local SPAWN_KEY_LOOK = 0.1
local nextSpawnKeyLook = 0
local function watchSpawnMenuKey(now)
	if now < nextSpawnKeyLook then return end
	nextSpawnKeyLook = now + SPAWN_KEY_LOOK
	local name = input.LookupBinding("+menu")
	local code = name and input.GetKeyCode(name)
	local held = code and code > 0 and input.IsButtonDown(code) and not gui.IsGameUIVisible() and not chatOpen
	if held and not spawnOpen then
		spawnOpen, Input.spawnOpenByKey = true, true
		inputChanged()
		if PP.Desktop and PP.Desktop.Raise then PP.Util.NextFrame(nil, PP.Desktop.Raise) end
	elseif not held and spawnOpen and Input.spawnOpenByKey then
		spawnOpen, Input.spawnOpenByKey = false, false
		inputChanged()
	end
end

-- What the keyboard is typing into, if anything: a text field or a web page. A window that merely holds
-- the keyboard (most addon windows do, by MakePopup) isn't typing.
local TYPING = PP.Classes.typing
local function typing()
	local focus = vgui.GetKeyboardFocus()
	return IsValid(focus) and TYPING[focus:GetClassName()] == true
end

-- Hotkeys stay quiet while the player is typing or looking at the game's own UI.
-- Another addon's window being open doesn't silence them: pinning what is on screen is for those.
local function hotkeysSuppressed()
	return chatOpen or gui.IsConsoleVisible() or gui.IsGameUIVisible() or not system.HasFocus()
		or input.IsKeyTrapping() or typing()
end

-- pressed: true (press), false (release) or "repeat" (only repeating bindings). Handlers are collected
-- first because they may rebind keys (keyboard navigation changes its keys with its state).
local function runBindings(key, pressed)
	local fns = {}
	for _, binding in pairs(binds) do
		if binding.key == key and (pressed ~= "repeat" or binding.repeating) then
			local fn = pressed and binding.press or binding.release
			if fn then fns[#fns + 1] = fn end
		end
	end
	for _, fn in ipairs(fns) do fn() end
end

local function hasRepeatingBinding(key)
	for _, binding in pairs(binds) do
		if binding.key == key and binding.repeating then return true end
	end
	return false
end

-- Whether something other than this addon shows a cursor: the chat, a screen clicker someone else
-- turned on, or a window that takes the mouse (the spawn menu, the C menu, another addon's). Our own
-- windows don't count: they show a cursor because they take the mouse, and would keep each other
-- taking it for ever.
local ourPanel = PP.Util.IsOurPanel

local function foreignCursor()
	if not vgui.CursorVisible() or gui.IsGameUIVisible() then return false end
	if chatOpen or Input.foreignClicker then return true end
	for _, p in ipairs(vgui.GetWorldPanel():GetChildren()) do
		if p:IsVisible() and p:IsMouseInputEnabled() and p:IsPopup() and not ourPanel(p) then return true end
	end
	return false
end

local function think()
	local alt = system.HasFocus() and (input.IsKeyDown(KEY_LALT) or input.IsKeyDown(KEY_RALT))
	if alt ~= altHeld then
		altHeld = alt
		inputChanged()
	end

	-- Other addons turn the screen clicker off as well: ours comes back while a reason wants it.
	local visible = vgui.CursorVisible()
	if Input.clickerOn and not visible then
		rawClicker(true)
		visible = vgui.CursorVisible()
	end

	-- No hook says a cursor appeared, but asking whether one shows is a single cheap call, so it
	-- is asked every frame: the frame it appears, what shows it is looked for, and windows take the
	-- mouse at once. Once they do, they keep a cursor on screen themselves, so whether the other one
	-- has gone has to be looked for now and then; being a moment late there costs nothing.
	local now = RealTime()
	if visible ~= cursorSeen or (cursorShown and now >= nextCursorLook) then
		cursorSeen = visible
		nextCursorLook = now + CURSOR_LOOK
		local cursor = foreignCursor()
		if cursor ~= cursorShown then
			cursorShown = cursor
			inputChanged()
		end
	end

	watchSpawnMenuKey(now)

	local gate = hotkeysSuppressed()
	for key in pairs(watched) do
		local isDown = input.IsKeyDown(key)
		local was = keysDown[key]
		if gate then
			-- End what was started, and ignore keys held through the gate until they are released.
			if was then runBindings(key, false) end
			if isDown then keysDown[key] = false else keysDown[key] = nil end
			nextRepeat[key] = nil
		elseif isDown and was == nil then
			keysDown[key] = true
			if hasRepeatingBinding(key) then nextRepeat[key] = now + REPEAT_DELAY end
			runBindings(key, true)
		elseif not isDown and was ~= nil then
			keysDown[key] = nil
			nextRepeat[key] = nil
			if was then runBindings(key, false) end
		elseif isDown and was and nextRepeat[key] and now >= nextRepeat[key] then
			nextRepeat[key] = now + REPEAT_INTERVAL
			runBindings(key, "repeat")
		end
	end
	-- Keys no longer bound are forgotten once released (until then they still count as held).
	for key in pairs(keysDown) do
		if not watched[key] and not input.IsKeyDown(key) then keysDown[key] = nil end
	end
	for _, fn in pairs(frames) do fn() end
end

hook.Add("Think", "PinnedPanels.Input", think)

-- Runs fn every frame from the addon's one Think hook, until called again with nil. For work that has to
-- hold from one frame to the next; it must stay as cheap as a few getters.
function Input.EachFrame(id, fn)
	frames[id] = fn
end

-- ── Key bindings ────────────────────────────────────────────

-- Calls press/release when key goes down/up, and press again while held if repeating. KEY_NONE or nil
-- removes the binding. A key already held when it gets a binding waits for its next press, and a held
-- key stays held through rebinding (navigation rebinds its keys from inside their own handlers), so it
-- doesn't press again.
function Input.SetKey(id, key, press, release, repeating)
	if key == KEY_NONE then key = nil end
	binds[id] = key and { key = key, press = press, release = release, repeating = repeating } or nil
	watched = {}
	for _, binding in pairs(binds) do watched[binding.key] = true end
	for k in pairs(nextRepeat) do
		if not watched[k] then nextRepeat[k] = nil end
	end
end

function Input.ShiftHeld()
	return input.IsKeyDown(KEY_LSHIFT) or input.IsKeyDown(KEY_RSHIFT)
end

function Input.CtrlHeld()
	return input.IsKeyDown(KEY_LCONTROL) or input.IsKeyDown(KEY_RCONTROL)
end

-- The game bind of a key we act on doesn't run too. F1-F12 never reach this hook. The last bind
-- pressed is kept for a waiting pin to learn its opener from (Openers.FromBind).
hook.Add("PlayerBindPress", "PinnedPanels.Input", function(_, bind, pressed, code)
	if pressed then Input.lastBind, Input.lastBindTime = bind, RealTime() end
	if pressed and code and watched[code] and not hotkeysSuppressed() then return true end
end)

-- Movement binds aren't stopped by PlayerBindPress, so keys we are acting on (held since their press
-- fired) also have their bind's movement and buttons cleared.
local BIND_BUTTONS = {
	["+attack"] = IN_ATTACK,
	["+attack2"] = IN_ATTACK2,
	["+jump"] = IN_JUMP,
	["+duck"] = IN_DUCK,
	["+forward"] = IN_FORWARD,
	["+back"] = IN_BACK,
	["+use"] = IN_USE,
	["+moveleft"] = IN_MOVELEFT,
	["+moveright"] = IN_MOVERIGHT,
	["+left"] = IN_LEFT,
	["+right"] = IN_RIGHT,
	["+reload"] = IN_RELOAD,
	["+speed"] = IN_SPEED,
	["+walk"] = IN_WALK,
}

hook.Add("CreateMove", "PinnedPanels.Input", function(cmd)
	if not next(keysDown) then return end
	local buttons, changed = cmd:GetButtons(), false
	for key, pressed in pairs(keysDown) do
		local bind = pressed and input.LookupKeyBinding(key)
		if bind then
			local button = BIND_BUTTONS[bind]
			if button then
				buttons = bit.band(buttons, bit.bnot(button))
				changed = true
			end
			if bind == "+forward" or bind == "+back" then cmd:SetForwardMove(0) end
			if bind == "+moveleft" or bind == "+moveright" then cmd:SetSideMove(0) end
		end
	end
	if changed then cmd:SetButtons(buttons) end
end)

-- ── Cursor ──────────────────────────────────────────────────

-- The only caller of gui.EnableScreenClicker. The cursor shows while any reason wants it and is only
-- turned off by us if we turned it on; its position comes back like the spawn menu's.
function Input.Cursor(reason, on)
	Input.reasons[reason] = on or nil
	local want = next(Input.reasons) ~= nil
	if want == Input.clickerOn then return end
	Input.clickerOn = want
	if want then
		rawClicker(true)
		RestoreCursorPosition()
	elseif not Input.foreignClicker then
		-- Someone else's stays on: theirs to turn off.
		RememberCursorPosition()
		rawClicker(false)
	end
end

-- In cursor mode a click on empty screen goes to the world, with the weapon aiming at the cursor, as in
-- the C menu: change a pinned tool's setting, then click the prop. Other addons (Wire's sound browser,
-- PAC3's editor) switch the world clicker too, so it is only turned off by us if we turned it on, and
-- turned on again if someone switched it off while cursor mode lasts. Looked at every WORLD_LOOK s.
local WORLD_LOOK = 0.25
local nextWorldLook = 0
function Input.UpdateWorldClicker()
	local world = vgui.GetWorldPanel()
	if not IsValid(world) then return end
	local want = Input.cursorMode and PP.Settings.Get("worldClick") == true
	if want then
		if world:IsWorldClicker() then return end
		world:SetWorldClicker(true)
		Input.worldClickerOurs = true
	elseif Input.worldClickerOurs then
		Input.worldClickerOurs = nil
		world:SetWorldClicker(false)
	end
end

Input.EachFrame("PinnedPanels.WorldClick", function()
	local now = RealTime()
	if now < nextWorldLook then return end
	nextWorldLook = now + WORLD_LOOK
	if Input.cursorMode or Input.worldClickerOurs then Input.UpdateWorldClicker() end
end)

function Input.SetCursorMode(on)
	on = on == true
	if Input.cursorMode == on then return end
	Input.cursorMode = on
	if not on then Input.broughtClicker = nil end
	Input.Cursor("cursor", on)
	Input.UpdateWorldClicker()
	hook.Run("PinnedPanelsCursorMode", on)
	inputChanged()
end

hook.Add("PinnedPanelsSettingChanged", "PinnedPanels.WorldClick", function(key)
	if key == "worldClick" then Input.UpdateWorldClicker() end
end)

hook.Add("ShutDown", "PinnedPanels.WorldClick", function()
	if Input.worldClickerOurs and IsValid(vgui.GetWorldPanel()) then vgui.GetWorldPanel():SetWorldClicker(false) end
end)

-- Windows take the mouse whenever there is a cursor to click them with: in cursor mode, while the spawn
-- menu or the C menu is open, and with anything else that shows one.
function Input.Interactive()
	return Input.cursorMode or spawnOpen or contextOpen or cursorShown
end

-- Windows set to show with the C menu appear only while it is open.
function Input.ContextOpen()
	return contextOpen
end

-- Whether the player holds the tool gun. No client hook hears every weapon change (PlayerSwitchWeapon
-- is predicted: not on the client in single-player), so it is looked at every TOOLGUN_LOOK seconds.
local TOOLGUN_LOOK = 0.2
local nextToolgunLook = 0
Input.toolgunOut = Input.toolgunOut or false

function Input.ToolgunOut()
	return Input.toolgunOut
end

Input.EachFrame("PinnedPanels.Toolgun", function()
	local now = RealTime()
	if now < nextToolgunLook then return end
	nextToolgunLook = now + TOOLGUN_LOOK
	local ply = LocalPlayer()
	local weapon = IsValid(ply) and ply:GetActiveWeapon()
	local out = IsValid(weapon) and weapon:GetClass() == "gmod_tool"
	if out ~= Input.toolgunOut then
		Input.toolgunOut = out
		inputChanged()
	end
end)

function Input.AltHeld()
	return altHeld
end

hook.Add("OnSpawnMenuOpen", "PinnedPanels.Input", function()
	spawnOpen, Input.spawnOpenByKey = true, false
	inputChanged()
end)

hook.Add("OnSpawnMenuClose", "PinnedPanels.Input", function()
	spawnOpen, Input.spawnOpenByKey = false, false
	inputChanged()
end)

-- The C menu shows its own cursor, like the spawn menu, so it needs no cursor reason of ours.
hook.Add("OnContextMenuOpen", "PinnedPanels.Input", function()
	contextOpen = true
	inputChanged()
end)

hook.Add("OnContextMenuClose", "PinnedPanels.Input", function()
	contextOpen = false
	inputChanged()
end)

hook.Add("StartChat", "PinnedPanels.Input", function() chatOpen = true end)
hook.Add("FinishChat", "PinnedPanels.Input", function() chatOpen = false end)

-- ── Text focus ──────────────────────────────────────────────
-- Our windows and dialogs (marked ppTakesKeyboard) take the keyboard only while a
-- text entry inside them has focus, never on hover.

local function windowOf(p)
	while IsValid(p) do
		if p.ppTakesKeyboard then return p end
		p = p:GetParent()
	end
end

hook.Add("OnTextEntryGetFocus", "PinnedPanels.Input", function(p)
	local windowPanel = windowOf(p)
	if windowPanel then windowPanel:SetKeyboardInputEnabled(true) end
end)

hook.Add("OnTextEntryLoseFocus", "PinnedPanels.Input", function(p)
	local windowPanel = windowOf(p)
	if windowPanel then windowPanel:SetKeyboardInputEnabled(false) end
end)
