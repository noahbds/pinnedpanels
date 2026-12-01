-- Everything this addon reads of GMod's own panels that isn't public API: the spawn menu's parts, the
-- fields Derma controls keep their state in. When a GMod update renames one, it is fixed here, and the
-- check at the end says in the console which one went missing.

local PP = PinnedPanels
PP.Compat = PP.Compat or {}
local Compat = PP.Compat

-- The fields of a DFrame that are its own chrome, not what was put in it.
Compat.DFRAME_CHROME = { "btnClose", "btnMaxim", "btnMinim", "lblTitle", "imgIcon" }

-- The convar a stock control is tied to (DCheckBox, DComboBox, DNumberScratch, DTextEntry keep it in
-- m_strConVar; a DNumSlider in its DNumberScratch).
function Compat.ConVarOf(p)
	local cv = IsValid(p) and p.m_strConVar
	return isstring(cv) and cv ~= "" and cv or nil
end

-- A DMenu, or a part of one (DMenu marks itself with SetIsMenu).
function Compat.IsMenuComponent(p)
	return p.m_bIsMenuComponent == true
end

-- The name a control panel row shows for its setting.
function Compat.NiceName(p)
	local name = p.m_NiceName
	return isstring(name) and name ~= "" and name or nil
end

-- The tabs of a DPropertySheet ({ Tab, Panel } each), or of a spawn menu tab's tool list.
function Compat.Items(p)
	local items = IsValid(p) and p.Items
	return istable(items) and items or nil
end

-- A collapsible category's header (DCollapsibleCategory.Header).
function Compat.Header(p)
	local header = p.Header
	return IsValid(header) and header or nil
end

-- The picture on a DButton or DLabel, if it has one.
function Compat.Image(p)
	return IsValid(p.m_Image) and p.m_Image or nil
end

-- The spawn menu's two halves: the creation menu and the tool menu.
function Compat.SpawnMenuParts(spawnMenu)
	spawnMenu = spawnMenu or g_SpawnMenu
	if not IsValid(spawnMenu) then return {} end
	local parts = {}
	if IsValid(spawnMenu.CreateMenu) then parts[#parts + 1] = spawnMenu.CreateMenu end
	if IsValid(spawnMenu.ToolMenu) then parts[#parts + 1] = spawnMenu.ToolMenu end
	return parts
end

function Compat.CreationMenu()
	return IsValid(g_SpawnMenu) and IsValid(g_SpawnMenu.CreateMenu) and g_SpawnMenu.CreateMenu or nil
end

-- Once the game is up: whatever of the above is missing is said, once, in the console. The addon goes
-- on without it; the features that need it don't work.
local function selfCheck()
	local missing = {}
	if IsValid(g_SpawnMenu) then
		if not IsValid(g_SpawnMenu.CreateMenu) then missing[#missing + 1] = "g_SpawnMenu.CreateMenu" end
		if not IsValid(g_SpawnMenu.ToolMenu) then missing[#missing + 1] = "g_SpawnMenu.ToolMenu" end
		if IsValid(g_SpawnMenu.CreateMenu) and not Compat.Items(g_SpawnMenu.CreateMenu) then
			missing[#missing + 1] = "CreateMenu.Items"
		end
	end
	local menu = DermaMenu()
	if not Compat.IsMenuComponent(menu) then missing[#missing + 1] = "DMenu.m_bIsMenuComponent" end
	menu:Remove()
	local box = vgui.Create("DCheckBox")
	box:SetConVar("pinnedpanels_world_click")
	if not Compat.ConVarOf(box) then missing[#missing + 1] = "DCheckBox.m_strConVar" end
	box:Remove()
	Compat.missing = missing
	if #missing > 0 then
		MsgC(Color(255, 120, 120), "[Pinned Panels] ", color_white,
			"GMod no longer has: " .. table.concat(missing, ", ") .. ". Some features won't work.\n")
	end
end
Compat.SelfCheck = selfCheck

hook.Add("InitPostEntity", "PinnedPanels.Compat", function() timer.Simple(1, selfCheck) end)
