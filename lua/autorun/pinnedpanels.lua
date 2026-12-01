-- Loader: the server only sends the client files; the client includes them in order.
-- Files listed here must exist and be non-empty; order is load order.

local FILES = {
	"util.lua",
	"config.lua",
	"classes.lua",
	"compat.lua",
	"settings.lua",
	"storage.lua",
	"layout.lua",
	"input.lua",
	"sources.lua",
	"desktop.lua",
	"recipes.lua",
	"catch.lua",
	"openers.lua",
	"trace.lua",
	"embed_shield.lua",
	"embed.lua",
	"embed_colours.lua",
	"quick.lua",
	"seen.lua",
	"profiles.lua",
	"batch.lua",
	"actions.lua",
	"commands.lua",
	"nav.lua",
	"nav_controls.lua",
	"window_keys.lua",
	"vgui/theme.lua",
	"vgui/controls.lua",
	"vgui/dialogs.lua",
	"vgui/tabs.lua",
	"vgui/crop_editor.lua",
	"vgui/window.lua",
	"vgui/tab_drag.lua",
	"vgui/hud.lua",
	"vgui/taskbar.lua",
	"vgui/hub.lua",
	"vgui/hub_catalog.lua",
	"vgui/hub_pinned.lua",
	"vgui/hub_seen.lua",
	"vgui/hub_layout.lua",
	"vgui/hub_settings.lua",
	"vgui/palette.lua",
	"vgui/picker.lua",
	"vgui/pinbutton.lua",
}

if SERVER then
	for _, path in ipairs(FILES) do
		AddCSLuaFile("pinnedpanels/" .. path)
	end
	return
end

PinnedPanels = PinnedPanels or {}
PinnedPanels.VERSION = "2.5"

for _, path in ipairs(FILES) do
	include("pinnedpanels/" .. path)
end

hook.Run("PinnedPanelsLoaded")
print("Pinned Panels " .. PinnedPanels.VERSION .. " loaded")
