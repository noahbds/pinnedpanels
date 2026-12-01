-- Settings are archived client convars, each declared once with its type, range and default.
-- Reads come from a typed cache that the convar change callback keeps current; writes use ConVar:SetString.

local PP = PinnedPanels
PP.Settings = PP.Settings or {}
local Settings, Util = PP.Settings, PP.Util

Settings.defs = {}
Settings.order = {}
local values = {}

local function convarName(key)
	return "pinnedpanels_" .. key:gsub("%u", function(c) return "_" .. c:lower() end)
end

-- A key is stored by its name ("F6", "KP_ENTER"), so it reads in the console and in config.cfg, and
-- `pinnedpanels_key_cursor F6` works; "none" for no key.
local NO_KEY = "none"

local function encode(def, v)
	if def.type == "bool" then return v and "1" or "0" end
	if def.type == "color" then return Util.ColorToString(v) end
	if def.type == "key" then return v ~= KEY_NONE and input.GetKeyName(v) or NO_KEY end
	return tostring(v)
end

-- A key by its name, in any case, or by its number as stored before 2.5. nil when it is neither.
local function decodeKey(s)
	if s == "" or s:lower() == NO_KEY then return KEY_NONE end
	local n = tonumber(s)
	if n then return Util.Finite(n) and math.Round(n) or nil end
	local code = input.GetKeyCode(s)
	return code and code > 0 and code or nil
end

-- Anything invalid decodes to the default.
local function decode(def, s)
	if def.type == "bool" then
		local n = tonumber(s)
		if n == nil then return def.default end
		return n ~= 0
	elseif def.type == "key" then
		local code = decodeKey(s)
		if code == nil then return def.default end
		return code
	elseif def.type == "int" then
		local n = tonumber(s)
		if not Util.Finite(n) then return def.default end
		n = math.Round(n)
		if def.min then n = math.max(n, def.min) end
		if def.max then n = math.min(n, def.max) end
		return n
	elseif def.type == "enum" then
		for _, v in ipairs(def.values) do
			if v == s then return s end
		end
		return def.default
	elseif def.type == "color" then
		return Util.StringToColor(s) or Color(def.default.r, def.default.g, def.default.b, def.default.a)
	end
end

local function same(def, a, b)
	if def.type == "color" then
		return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a
	end
	return a == b
end

local function update(key, s)
	local def = Settings.defs[key]
	local value = decode(def, s)
	if same(def, value, values[key]) then return end
	values[key] = value
	hook.Run("PinnedPanelsSettingChanged", key, value)
end

-- def: { type = "bool"|"int"|"enum"|"color"|"key", default, min?, max?, values? (enum), page, section?,
-- label (loc key; key settings use their action's name), choices? (enum value → loc key) }
function Settings.Add(key, def)
	def.key = key
	def.convar = convarName(key)
	Settings.defs[key] = def
	Settings.order[#Settings.order + 1] = key

	local min, max = def.min, def.max
	if def.type == "bool" then min, max = 0, 1 end
	local cv = CreateClientConVar(def.convar, encode(def, def.default), true, false, "", min, max)
	def.cv = cv
	values[key] = decode(def, cv:GetString())
	-- A key stored as a number (before 2.5) is written again by its name.
	if def.type == "key" and tonumber(cv:GetString()) then cv:SetString(encode(def, values[key])) end
	cvars.AddChangeCallback(def.convar, function(_, _, new) update(key, new) end, "PinnedPanels.Settings")
end

-- Colours are shared cached objects: read them, never modify them.
function Settings.Get(key)
	return values[key]
end

function Settings.Set(key, value)
	local def = Settings.defs[key]
	def.cv:SetString(encode(def, value))
	update(key, def.cv:GetString())
end

function Settings.Reset(key)
	Settings.Set(key, Settings.defs[key].default)
end

-- ── Declarations ────────────────────────────────────────────

Settings.Add("profileAuto",
	{
		type = "enum",
		values = { "off", "gamemode", "server" },
		default = "off",
		page = "general",
		section = "behavior",
		label = "opt.profile_auto",
		choices = { off = "profile.off", gamemode = "profile.gamemode", server = "profile.server" }
	})
Settings.Add("autoRestore",
	{ type = "bool", default = true, page = "general", section = "behavior", label = "opt.autorestore" })
Settings.Add("idleOpacity",
	{
		type = "int",
		min = 0,
		max = 100,
		default = 100,
		page = "general",
		section = "behavior",
		label = "opt.idle_alpha"
	})
Settings.Add("navEverywhere",
	{ type = "bool", default = false, page = "general", section = "behavior", label = "opt.kbnav_outside" })
Settings.Add("animations",
	{ type = "bool", default = true, page = "appearance", section = "colors", label = "opt.animations" })
Settings.Add("worldClick",
	{ type = "bool", default = true, page = "general", section = "behavior", label = "opt.world_click" })
Settings.Add("windowKeys",
	{ type = "bool", default = true, page = "general", section = "behavior", label = "opt.window_keys" })
Settings.Add("pinButton",
	{ type = "bool", default = true, page = "general", section = "behavior", label = "opt.pin_button" })
Settings.Add("snap", { type = "bool", default = true, page = "general", section = "snapping", label = "opt.snap" })
Settings.Add("edgeTiling",
	{ type = "bool", default = true, page = "general", section = "snapping", label = "opt.edge_tiling" })
Settings.Add("snapDistance",
	{ type = "int", min = 0, max = 40, default = 12, page = "general", section = "snapping", label = "opt.snap_dist" })
Settings.Add("uiScale",
	{
		type = "enum",
		values = { "auto", "75", "100", "125", "150", "175", "200" },
		default = "auto",
		page = "appearance",
		section = "colors",
		label = "opt.ui_scale",
		choices = {
			auto = "scale.auto",
			["75"] = "scale.75",
			["100"] = "scale.100",
			["125"] = "scale.125",
			["150"] = "scale.150",
			["175"] = "scale.175",
			["200"] = "scale.200"
		}
	})
Settings.Add("colorBg",
	{
		type = "color",
		default = Color(235, 238, 242, 250),
		page = "appearance",
		section = "colors",
		label = "color.panel_bg"
	})
Settings.Add("colorHeader",
	{
		type = "color",
		default = Color(32, 35, 42, 255),
		page = "appearance",
		section = "colors",
		label = "color.header_bar"
	})
Settings.Add("colorText",
	{
		type = "color",
		default = Color(240, 245, 255, 255),
		page = "appearance",
		section = "colors",
		label = "color.header_text"
	})
Settings.Add("taskbar",
	{ type = "bool", default = true, page = "taskbar", section = "taskbar", label = "opt.taskbar_enable" })
Settings.Add("taskbarSide",
	{
		type = "enum",
		values = { "bottom", "top", "left", "right" },
		default = "bottom",
		page = "taskbar",
		section = "taskbar",
		label = "lbl.position",
		choices = { bottom = "pos.bottom", top = "pos.top", left = "pos.left", right = "pos.right" }
	})
Settings.Add("taskbarShow",
	{
		type = "enum",
		values = { "all", "minimized" },
		default = "all",
		page = "taskbar",
		section = "taskbar",
		label = "opt.taskbar_show",
		choices = { all = "tbshow.all", minimized = "tbshow.minimized" }
	})
Settings.Add("taskbarAlign",
	{
		type = "enum",
		values = { "start", "center", "end" },
		default = "center",
		page = "taskbar",
		section = "taskbar",
		label = "opt.taskbar_align",
		choices = { start = "tbalign.start", center = "tbalign.center", ["end"] = "tbalign.end" }
	})
Settings.Add("taskbarSize",
	{
		type = "int",
		min = 20,
		max = 64,
		default = 32,
		page = "taskbar",
		section = "taskbar",
		label = "opt.bar_thickness"
	})
Settings.Add("taskbarAutoHide",
	{ type = "bool", default = false, page = "taskbar", section = "taskbar", label = "opt.reveal_hover" })
Settings.Add("taskbarLabels",
	{ type = "bool", default = true, page = "taskbar", section = "taskbar", label = "opt.show_labels" })
Settings.Add("taskbarColorBg",
	{
		type = "color",
		default = Color(20, 22, 30, 220),
		page = "taskbar",
		section = "colors",
		label = "color.background"
	})
Settings.Add("taskbarColorText",
	{ type = "color", default = Color(220, 225, 235, 255), page = "taskbar", section = "colors", label = "color.text" })
Settings.Add("taskbarColorAccent",
	{
		type = "color",
		default = Color(60, 140, 255, 255),
		page = "taskbar",
		section = "colors",
		label = "color.accent"
	})
-- Keyboard navigation between windows; they only take their keys while navigation is on.
Settings.Add("navNext",
	{ type = "key", default = KEY_RIGHT, page = "controls", section = "nav", label = "kb.focus_next" })
Settings.Add("navPrev",
	{ type = "key", default = KEY_LEFT, page = "controls", section = "nav", label = "kb.focus_prev" })
Settings.Add("navTabNext",
	{ type = "key", default = KEY_RBRACKET, page = "controls", section = "nav", label = "kb.tab_next" })
Settings.Add("navTabPrev",
	{ type = "key", default = KEY_LBRACKET, page = "controls", section = "nav", label = "kb.tab_prev" })
Settings.Add("navEnter",
	{ type = "key", default = KEY_DOWN, page = "controls", section = "nav", label = "kb.enter_nav" })
Settings.Add("navUse", { type = "key", default = KEY_ENTER, page = "controls", section = "nav", label = "kb.use" })
-- Key settings for actions (pinnedpanels_key_<action>) are declared by actions.lua, one per bindable action.
