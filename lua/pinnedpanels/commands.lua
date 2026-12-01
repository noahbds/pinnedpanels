-- Console commands that are not actions: binding peek, pinning by source, listing, diagnostics and
-- reloading the addon. (Every action has its own pinnedpanels_<action> command, made in actions.lua.)

local PP = PinnedPanels
local Layout, Sources, Storage, Desktop = PP.Layout, PP.Sources, PP.Storage, PP.Desktop

-- +pinnedpanels_peek / -pinnedpanels_peek for binding peek with "bind".
concommand.Add("+pinnedpanels_peek", function() Desktop.Peek(true) end)
concommand.Add("-pinnedpanels_peek", function() Desktop.Peek(false) end)

-- The raw argument string keeps "tool:weld" whole; the console splits arguments at ":".
concommand.Add("pinnedpanels_pin", function(_, _, _, argStr)
	local src = string.Trim(argStr or ""):gsub('^"(.*)"$', "%1")
	if not Sources.catalogue[src] then
		print("[Pinned Panels] Unknown source: " .. src .. " (try tool:weld or creation:#spawnmenu.content_tab)")
		return
	end
	Desktop.PinSource(src)
end, function(cmd, argStr)
	local prefix = string.Trim(argStr):lower()
	local out = {}
	for key in pairs(Sources.catalogue) do
		if key:lower():sub(1, #prefix) == prefix then out[#out + 1] = cmd .. " " .. key end
	end
	table.sort(out)
	return out
end, "Pin a tool or content tab, e.g. pinnedpanels_pin tool:weld")

concommand.Add("pinnedpanels_list", function()
	for _, w in ipairs(Layout.Windows()) do
		print(string.format("%-5s %-9s %5d,%-5d %5dx%-5d %s%s", w.id, w.state, w.x, w.y, w.w, w.h,
			Layout.Title(w), Desktop.heldBack[w.id] and "  (hidden)" or ""))
		for i, t in ipairs(w.tabs) do
			local here = Sources.Get(t.src) or (t.adopt and PP.Recipes.IsLive(w, t))
			print(string.format("      %s %s%s", i == w.active and "*" or " ", t.src, here and ""
				or (t.adopt and "  (waiting)" or "  (unavailable)")))
		end
	end
	print(string.format("[Pinned Panels] %d window(s).", #Layout.Windows()))
end, nil, "List pinned windows and their tabs")

-- pinnedpanels_debug perf: what the addon costs. At once, the time of the work that runs often (the HUD's
-- windows looked up, the desktop reconciled) and the panel count; then, after
-- PERF_WATCH seconds of play, how often the costly work ran.
local PERF_WATCH = 10

local function timeOf(fn, runs)
	local start = SysTime()
	for _ = 1, runs do fn() end
	return (SysTime() - start) / runs * 1000
end

local function perf()
	local Recipes = PP.Recipes
	print(string.format("[Pinned Panels] perf: %d Lua panels, %d windows, %d embedded, %d seen",
		#vgui.GetAll(), #Layout.Windows(), table.Count(PP.Embed.live), table.Count(PP.Seen.entries)))
	print(string.format("  HUD windows looked up   %.4f ms", timeOf(Recipes.HudPanels, 100)))
	print(string.format("  desktop reconciled      %.4f ms", timeOf(Desktop.Reconcile, 10)))
	-- Counted by wrapping what is called through its table, and by the events the rest runs on.
	local counts = { catch = 0, reconcile = 0, seenScans = 0, flushes = 0 }
	local catch, reconcile = Recipes.Catch, Desktop.Reconcile
	Recipes.Catch = function(...)
		counts.catch = counts.catch + 1
		return catch(...)
	end
	Desktop.Reconcile = function(...)
		counts.reconcile = counts.reconcile + 1
		return reconcile(...)
	end
	hook.Add("PinnedPanelsFlushed", "PinnedPanels.Perf", function()
		counts.flushes = counts.flushes + 1
		counts.seenScans = counts.seenScans + 1
	end)
	hook.Add("PinnedPanelsCatalogChanged", "PinnedPanels.Perf", function() counts.seenScans = counts.seenScans + 1 end)
	print(string.format("  counting for %d s…", PERF_WATCH))
	timer.Create("PinnedPanels.Perf", PERF_WATCH, 1, function()
		if Recipes.Catch ~= catch then Recipes.Catch = catch end
		if Desktop.Reconcile ~= reconcile then Desktop.Reconcile = reconcile end
		hook.Remove("PinnedPanelsFlushed", "PinnedPanels.Perf")
		hook.Remove("PinnedPanelsCatalogChanged", "PinnedPanels.Perf")
		print(string.format("[Pinned Panels] in %d s: %d catches, %d reconciles, %d layout flushes, %d Seen scans",
			PERF_WATCH, counts.catch, counts.reconcile, counts.flushes, counts.seenScans))
	end)
end

-- pinnedpanels_debug panels: what the desktop holds, to check that merging and splitting leave nothing
-- behind. nav: keyboard navigation's state. perf: what the addon costs.
concommand.Add("pinnedpanels_debug", function(_, _, args)
	if args[1] == "perf" then return perf() end
	if args[1] == "nav" then
		local Nav, el = PP.Nav, PP.Nav.element
		print(string.format("[Pinned Panels] nav: %s, window %s, %d controls, focused %s", Nav.state,
			tostring(Desktop.focused),
			#Nav.Elements(), IsValid(el) and (el.ClassName or el:GetClassName()) or "none"))
		return
	end
	if args[1] ~= "panels" then
		print("[Pinned Panels] usage: pinnedpanels_debug panels | nav | perf")
		return
	end
	local controls, hosts, built = 0, 0, 0
	for _, windowPanel in pairs(Desktop.panels) do
		if IsValid(windowPanel) then
			controls = controls + 1
			for _, host in pairs(windowPanel.hosts) do
				hosts = hosts + 1
				if host.built then built = built + 1 end
			end
		end
	end
	print(string.format(
		"[Pinned Panels] %d windows in the layout, %d window controls, %d tab hosts (%d built), %d embedded, taskbar %s, %d Lua panels in total",
		#Layout.Windows(), controls, hosts, built, table.Count(PP.Embed.live), IsValid(Desktop.taskbar) and "on"
		or "off", #vgui.GetAll()))
end, nil, "Pinned Panels diagnostics: pinnedpanels_debug panels | nav | perf")

-- Re-runs the loader: windows rebuild from the saved document, with no duplicate hooks or panels.
concommand.Add("pinnedpanels_reload", function()
	Storage.Flush()
	Desktop.Teardown()
	Desktop.heldBack = {}
	include("autorun/pinnedpanels.lua")
end, nil, "Reload Pinned Panels and rebuild every window")
