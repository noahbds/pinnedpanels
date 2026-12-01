-- What the addon knows about panel classes, as data: how the picker and the pin button treat a class
-- (recipes.lua), how keyboard navigation goes through it (nav_controls.lua), what is typed into
-- (input.lua), and per-addon profiles for windows whose needs are known. Other addons can add to all of
-- it through the API at the end, instead of this addon guessing for every addon; call it from the
-- PinnedPanelsLoaded hook, or any time after.

local PP = PinnedPanels
PP.Classes = PP.Classes or {}
local Classes = PP.Classes

local function set(list)
	local out = {}
	for _, c in ipairs(list) do out[c] = true end
	return out
end

-- ── The picker and the pin button ───────────────────────────
-- A panel is known by its class or any class that one is based on (an addon's "ContentIcon" is a
-- DButton), down to the engine's own. The nearest one in these lists decides.

-- Something by itself, however little is in it. A model preview is a DButton, but not one to click.
Classes.whole = set({
	"DModelPanel", "DHTML", "HTML", "HtmlPanel", "Awesomium", "Chromium", "RichText", "DListView", "DTree",
	"DProperties", "DColorMixer", "DFileBrowser", "DIconBrowser",
})
-- A piece of a control: no use without the rest of it.
Classes.piece = set({
	"DScrollBarGrip", "DVScrollBar", "DHScrollBar", "DHorizontalScroller", "DHorizontalDividerBar",
	"DVerticalDividerBar", "DListView_Column", "DListView_DraggerBar", "DListViewLabel", "DListViewHeaderLabel",
	"DTree_Node_Button", "DCategoryHeader", "DExpandButton", "DMenuOption", "DMenuBar", "DTooltip",
	"DBubbleContainer", "DPanelOverlay", "DNotify", "ScrollBar", "ScrollBarSlider", "MenuItem",
})
-- One thing to click, drag or type in.
Classes.click = set({
	"DButton", "DCheckBoxLabel", "DNumSlider", "DNumberScratch", "DSlider", "DTextEntry", "DNumPad", "DRGBPicker",
	"DAlphaBar", "DListViewLine", "DListView_Line", "DListBoxItem", "DTree_Node", "DProperty_Generic",
	"ImageCheckBox", "DLabelURL", "Button", "CheckButton", "RadioButton", "ToggleButton", "Slider", "TextEntry",
	"URLLabel",
})
-- Text or a picture: only something to pin when an addon made it take clicks.
Classes.shown = set({
	"DLabel", "DImage", "DSprite", "DShape", "DKillIcon", "DProgress", "ModelImage", "Label", "ImagePanel",
	"Material",
})
-- Gone in a moment: never pinned.
Classes.transient = set({ "DMenu", "DMenuOption", "DTooltip", "DMenuBar" })
-- A web page: one that fills the screen is a scene (a loading screen, a MOTD), not a window.
Classes.web = set({ "HTML", "HtmlPanel", "Awesomium", "Chromium" })

-- ── Keyboard navigation ─────────────────────────────────────
Classes.navSkip = set({
	"DLabel", "Label", "DImage", "Image", "DDivider", "Divider", "DExpandButton", "DVScrollBar", "DHScrollBar",
})
Classes.navColorContainers = set({ "DColorMixer", "CtrlColor", "DColorCombo", "DColorPalette" })
Classes.navContainers = set({
	"ControlPanel", "DForm", "DCollapsibleCategory", "DScrollPanel", "DPropertySheet", "DFrame", "DCategoryList",
	"DTree", "DTree_Node", "DListLayout", "DIconLayout", "DTileLayout", "ContentContainer", "SpawnmenuContentPanel",
	"DMenu", "DMenuBar", "PinnedPanelsScroll", "PinnedPanelsClip", "PinnedPanelsTabHost",
	"DColorMixer", "CtrlColor", "DColorCombo", "DColorPalette",
})
Classes.navLeaves = set({
	"DButton", "DImageButton", "DComboBox", "DTextEntry", "DNumSlider", "DTree_Node_Button", "DRGBPicker",
	"DAlphaBar", "DNumberWang", "PinnedPanelsSearch",
})

-- What the keyboard is typing into when it has the focus: a text field or a web page.
Classes.typing = set({ "TextEntry", "HTML", "Awesomium", "Chromium" })

-- ── Profiles ────────────────────────────────────────────────
-- What is known about one addon's window, keyed by its class (as registered with vgui.Register) or by
-- the file that makes it ("lua/..."):
--   needsKeyboard = true    it types without a text field the game knows of (an editor)
--   recipe = { kind = "command", command = "name" }   how it is opened again, when that is known
--   pinnable = false        never offered, nor taken
Classes.profiles = Classes.profiles or {}
local BUILT_IN = {
	-- Wire's E2 editor: its own text editor reads the keys.
	Expression2EditorFrame = { needsKeyboard = true },
	-- StarfallEx's editor is a web page.
	StarfallFrame = { needsKeyboard = true },
	-- ULX's XGUI: shown and hidden by one command.
	xlib_Panel = { recipe = { kind = "command", command = "xgui" } },
	-- PAC3's editor: typed into, and opened by its command.
	pace_editor = { needsKeyboard = true, recipe = { kind = "command", command = "pac_editor" } },
}
for key, profile in pairs(BUILT_IN) do
	if Classes.profiles[key] == nil then Classes.profiles[key] = profile end
end

-- The profile for a window's signature: by its class, else by its file. nil when none.
function Classes.ProfileFor(signature)
	if not signature then return nil end
	return (signature.class and Classes.profiles[signature.class]) or (signature.src and Classes.profiles[signature.src])
		or (signature.base and Classes.profiles[signature.base]) or nil
end

-- ── API for other addons ────────────────────────────────────

local KINDS = { whole = true, piece = true, click = true, shown = true, transient = true }

-- How the picker treats a class: "whole", "piece", "click", "shown", "transient" (never pinned), or nil
-- to forget what was said. Returns false for anything else.
function PinnedPanels.SetPanelKind(class, kind)
	if not isstring(class) or (kind ~= nil and not KINDS[kind]) then return false end
	for k in pairs(KINDS) do Classes[k][class] = nil end
	if kind then Classes[kind][class] = true end
	if PP.Recipes and PP.Recipes.ForgetKinds then PP.Recipes.ForgetKinds() end
	return true
end

-- What is known about a window, by its class or its file (see Profiles above); nil forgets it. Fields
-- are merged into what is known already.
function PinnedPanels.SetProfile(key, profile)
	if not isstring(key) then return false end
	if profile == nil then
		Classes.profiles[key] = nil
		return true
	end
	if not istable(profile) then return false end
	local known = Classes.profiles[key] or {}
	for k, v in pairs(profile) do known[k] = v end
	Classes.profiles[key] = known
	return true
end

-- How a window is opened again: a console command name, or a recipe table.
function PinnedPanels.SetOpener(key, recipe)
	if isstring(recipe) then recipe = { kind = "command", command = recipe } end
	if not istable(recipe) then return false end
	return PinnedPanels.SetProfile(key, { recipe = recipe })
end
