-- Layout profiles: named layouts in data/pinnedpanels/profiles/, saved and loaded by hand
-- (pinnedpanels_profile_save/load/list/delete), and switched by themselves per gamemode or per server
-- when the profileAuto setting says so. The layout on screen is always layout.json; a profile is a copy
-- of it kept for later. Switching saves the layout under the profile being left before loading the next
-- one, so nothing is lost, and a profile seen for the first time starts from the layout as it is.
-- The server's address is only read here, to name a file; it is never sent anywhere.

local PP = PinnedPanels
PP.Profiles = PP.Profiles or {}
local Profiles = PP.Profiles
local Layout, Storage, Settings = PP.Layout, PP.Storage, PP.Settings

local DIR = "pinnedpanels/profiles/"
local CURRENT = "pinnedpanels/profile_current.txt" -- the profile the layout on screen belongs to
local MAX_NAME = 48

-- A profile's name as a file name: lower case letters, digits, "_" and "-", nothing else.
function Profiles.Clean(name)
	if not isstring(name) then return nil end
	name = name:lower():gsub("[^%w_%-]", "_"):sub(1, MAX_NAME)
	return name ~= "" and name or nil
end

local function pathOf(name)
	return DIR .. name .. ".json"
end

-- The profile the automatic switch wants here, or nil when it is off.
function Profiles.AutoName()
	local how = Settings.Get("profileAuto")
	if how == "gamemode" then return Profiles.Clean("gm_" .. engine.ActiveGamemode()) end
	if how == "server" then
		local address = game.SinglePlayer() and "singleplayer" or game.GetIPAddress()
		return Profiles.Clean("sv_" .. address)
	end
end

function Profiles.Current()
	local name = file.Read(CURRENT, "DATA")
	return Profiles.Clean(name and string.Trim(name))
end

local function setCurrent(name)
	file.CreateDir("pinnedpanels")
	if name then file.Write(CURRENT, name) else file.Delete(CURRENT) end
end

function Profiles.Exists(name)
	name = Profiles.Clean(name)
	return name ~= nil and file.Exists(pathOf(name), "DATA")
end

function Profiles.List()
	local out = {}
	for _, f in ipairs(file.Find(DIR .. "*.json", "DATA")) do out[#out + 1] = f:sub(1, -6) end
	table.sort(out)
	return out
end

-- Keeps the layout on screen under name. Returns the cleaned name, or nil.
function Profiles.Save(name)
	name = Profiles.Clean(name)
	if not name then return nil end
	Storage.Flush()
	file.CreateDir("pinnedpanels/profiles")
	file.Write(pathOf(name), util.TableToJSON(Storage.Encode(Layout.Document()), true))
	return name
end

-- Puts the layout kept under name on screen. Returns true, or nil and why ("missing", "broken").
function Profiles.Load(name)
	name = Profiles.Clean(name)
	local raw = name and file.Read(pathOf(name), "DATA")
	if not raw then return nil, "missing" end
	local data = util.JSONToTable(raw, true)
	if not istable(data) then return nil, "broken" end
	Layout.Replace((Storage.Sanitize(data)))
	setCurrent(name)
	return true
end

function Profiles.Delete(name)
	name = Profiles.Clean(name)
	if not name or not file.Exists(pathOf(name), "DATA") then return false end
	file.Delete(pathOf(name))
	if Profiles.Current() == name then setCurrent(nil) end
	return true
end

-- Goes to profile name: the layout is kept under the profile it belonged to, then name's layout comes;
-- a name never used before keeps the layout as it is, now under that name.
function Profiles.Switch(name)
	name = Profiles.Clean(name)
	if not name then return false end
	local current = Profiles.Current()
	if current == name then return false end
	if current then Profiles.Save(current) end
	if Profiles.Exists(name) then
		Profiles.Load(name)
	else
		Profiles.Save(name)
		setCurrent(name)
	end
	return true
end

-- The automatic switch, once the layout is loaded and when the setting changes.
function Profiles.Apply()
	local name = Profiles.AutoName()
	if name and Profiles.Switch(name) then
		PP.Notify("hint", PP.L("profile.switched", name))
	end
end

hook.Add("InitPostEntity", "PinnedPanels.Profiles", function() timer.Simple(0.5, Profiles.Apply) end)
hook.Add("PinnedPanelsSettingChanged", "PinnedPanels.Profiles", function(key)
	if key == "profileAuto" then Profiles.Apply() end
end)
-- Leaving the game keeps the layout under its profile too.
hook.Add("ShutDown", "PinnedPanels.Profiles", function()
	local current = Profiles.Current()
	if current and Settings.Get("profileAuto") ~= "off" then Profiles.Save(current) end
end)

-- ── Console ─────────────────────────────────────────────────

concommand.Add("pinnedpanels_profile_save", function(_, _, args)
	local name = Profiles.Save(args[1])
	if not name then return print("[Pinned Panels] usage: pinnedpanels_profile_save <name>") end
	setCurrent(name)
	print("[Pinned Panels] layout saved as profile " .. name)
end, nil, "Keep the layout on screen as a named profile")

concommand.Add("pinnedpanels_profile_load", function(_, _, args)
	local current = Profiles.Current()
	local name = Profiles.Clean(args[1])
	if not name then return print("[Pinned Panels] usage: pinnedpanels_profile_load <name>") end
	if current and current ~= name then Profiles.Save(current) end
	local ok, why = Profiles.Load(name)
	print("[Pinned Panels] " ..
	(ok and ("profile " .. name .. " loaded") or ("no profile " .. name .. " (" .. why .. ")")))
end, function(cmd)
	local out = {}
	for _, name in ipairs(Profiles.List()) do out[#out + 1] = cmd .. " " .. name end
	return out
end, "Put a named layout profile on screen (the one on screen is kept under its own profile)")

concommand.Add("pinnedpanels_profile_list", function()
	local current = Profiles.Current()
	for _, name in ipairs(Profiles.List()) do print("  " .. name .. (name == current and "  (on screen)" or "")) end
	print(string.format("[Pinned Panels] %d profile(s).", #Profiles.List()))
end, nil, "List layout profiles")

concommand.Add("pinnedpanels_profile_delete", function(_, _, args)
	print("[Pinned Panels] " .. (Profiles.Delete(args[1]) and "profile deleted" or "no such profile"))
end, nil, "Delete a layout profile")
