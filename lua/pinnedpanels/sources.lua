-- The catalogue of pinnable things: tools and Utilities option pages ("tool:<name>"), spawn-menu
-- content tabs ("creation:<name>"), post-process panels ("postprocess:<name>") and the active tool
-- ("active:tool"), rebuilt on every PostReloadToolsMenu. Builds their content. Quick controls ("quick:<n>") are built
-- by Quick from their tab. Embedded
-- panels ("adopt:<n>") aren't in the catalogue: Embed answers for them while it holds them.

local PP = PinnedPanels
PP.Sources = PP.Sources or {}
local Sources = PP.Sources

Sources.HUB_TAB = "#pinnedpanels.spawn.tab"
Sources.ACTIVE = "active:tool"
Sources.catalogue = Sources.catalogue or {}
Sources.tools = Sources.tools or {}
Sources.creations = Sources.creations or {}
Sources.natives = Sources.natives or {}
-- C-menu desktop widgets ("desktop:<id>") are listed with the natives but aren't sources: pinning one
-- opens it as the C menu does and embeds it (Openers.PinDesktop).
Sources.desktops = Sources.desktops or {}
Sources.inFallback = false

local Limits = PP.Limits
local DEFAULT_SIZE = {
	tool = { Limits.DEFAULT_W, Limits.DEFAULT_H },
	creation = { 350, 560 },
	postprocess = { Limits.DEFAULT_W, Limits.DEFAULT_H },
	active = { Limits.DEFAULT_W, Limits.DEFAULT_H },
}

-- "#tool.weld.name" → the current language's text; unknown phrases fall back to the key without "#".
local function phrase(text)
	return PP.Util.Phrase(text, true)
end

-- ── Catalogue ───────────────────────────────────────────────

-- The spawn menu's tools and Utilities pages, deduped by ItemName, into catalogue. Returns the list.
local function readTools(catalogue)
	local tools = {}
	for _, tab in ipairs(spawnmenu.GetTools()) do
		for _, category in ipairs(istable(tab.Items) and tab.Items or {}) do
			for _, item in ipairs(category) do
				local key = istable(item) and isstring(item.ItemName) and PP.Src.Make("tool", item.ItemName)
				if key and not catalogue[key] then
					local sourceEntry = {
						kind = "tool",
						key = key,
						name = item.ItemName,
						text = item.Text or item.ItemName,
						category = phrase(category.Text),
						item = item,
					}
					catalogue[key] = sourceEntry
					tools[#tools + 1] = sourceEntry
				end
			end
		end
	end
	return tools
end

-- The spawn menu's content tabs, ours left out, into catalogue. Returns the list.
local function readCreationTabs(catalogue)
	local creations = {}
	for name, tab in pairs(spawnmenu.GetCreationTabs()) do
		if isstring(name) and name ~= Sources.HUB_TAB and isfunction(tab.Function) then
			local sourceEntry = {
				kind = "creation",
				key = "creation:" .. name,
				name = name,
				text = name,
				icon = tab.Icon,
				order = tab.Order or 1000,
				tooltip = tab.Tooltip,
				fn = tab.Function,
			}
			catalogue[sourceEntry.key] = sourceEntry
			creations[#creations + 1] = sourceEntry
		end
	end
	return creations
end

-- What is built natively like tools: the active tool window (whichever tool the tool gun has) and the
-- post-process effects, into catalogue; desktop widgets are listed with them but kept apart, in
-- desktops. Returns the list and desktops.
local function readNatives(catalogue)
	local natives, desktops = {}, {}
	local active = {
		kind = "active",
		key = Sources.ACTIVE,
		name = "tool",
		text = "#pinnedpanels.active.name",
		category = PP.L("native.toolgun"),
	}
	catalogue[active.key] = active
	natives[1] = active
	for id, w in pairs(list.Get("DesktopWindows")) do
		if isstring(id) and istable(w) and isfunction(w.init) then
			local sourceEntry = {
				kind = "desktop",
				key = PP.Src.Make("desktop", id),
				name = id,
				text = isstring(w.title) and w.title or id,
				category = PP.L("native.desktop"),
			}
			desktops[sourceEntry.key] = sourceEntry
			natives[#natives + 1] = sourceEntry
		end
	end
	for name, pp in pairs(list.Get("PostProcess")) do
		if isstring(name) and istable(pp) and isfunction(pp.cpanel) then
			local sourceEntry = {
				kind = "postprocess",
				key = "postprocess:" .. name,
				name = name,
				text = name,
				category = PP.L("native.postprocess"),
				cpanel = pp.cpanel,
			}
			catalogue[sourceEntry.key] = sourceEntry
			natives[#natives + 1] = sourceEntry
		end
	end
	return natives, desktops
end

local function byCategory(a, b)
	local ca, cb = a.category:lower(), b.category:lower()
	if ca ~= cb then return ca < cb end
	return phrase(a.text):lower() < phrase(b.text):lower()
end

-- Reads the spawn menu's lists and the natives into a new catalogue.
function Sources.RebuildCatalogue()
	local catalogue = {}
	local tools = readTools(catalogue)
	local creations = readCreationTabs(catalogue)
	local natives, desktops = readNatives(catalogue)
	table.sort(tools, byCategory)
	table.sort(natives, byCategory)
	table.sort(creations, function(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.name < b.name
	end)
	Sources.catalogue, Sources.tools, Sources.creations, Sources.natives, Sources.desktops = catalogue, tools,
		creations, natives, desktops
	hook.Run("PinnedPanelsCatalogChanged")
end

-- Our own fallback re-fires PostReloadToolsMenu; that must not rebuild the catalogue mid-build.
hook.Add("PostReloadToolsMenu", "PinnedPanels.Sources", function()
	if not Sources.inFallback then Sources.RebuildCatalogue() end
end)

local function adopted(src)
	return PP.Src.Is(src, "adopt")
end

local QUICK = { kind = "quick" }
local function quick(src)
	return PP.Src.Is(src, "quick")
end

function Sources.Get(src)
	if adopted(src) then return PP.Embed.live[src] end
	if quick(src) then return QUICK end
	return Sources.catalogue[src]
end

-- Resolved at call time so a language change shows up without a rebuild.
function Sources.Title(src)
	if quick(src) then return PP.L("quick.title") end
	local sourceEntry = Sources.catalogue[src] or Sources.desktops[src]
	if sourceEntry and sourceEntry.kind == "active" then
		local tool = Sources.ActiveTool()
		return PP.L("active.title", tool and phrase(tool.text) or PP.L("active.no_tool"))
	end
	if sourceEntry then return phrase(sourceEntry.text) end
	return phrase(PP.Src.Name(src) or src)
end

-- The catalogue entry of the tool selected on the tool gun, if it is one we know.
function Sources.ActiveTool()
	local mode = GetConVar("gmod_toolmode")
	return mode and Sources.catalogue[PP.Src.Make("tool", mode:GetString())] or nil
end

function Sources.DefaultSize(src)
	local size = DEFAULT_SIZE[PP.Src.Kind(src)] or DEFAULT_SIZE.tool
	return size[1], size[2]
end

-- ── Content ─────────────────────────────────────────────────

-- While fn runs, controlpanel.Get(name) returns panel, so hooks that fill a tool's panel by name fill
-- ours. Util.WithOverride restores the original on every path.
function Sources.WithControlPanelFallback(name, panel, fn)
	local original = controlpanel.Get
	Sources.inFallback = true
	local ok = PP.Util.WithOverride(controlpanel, "Get", function(n)
		if n == name then return panel end
		return original(n)
	end, fn)
	Sources.inFallback = false
	return ok
end

-- Build functions are other addons' code: errors are printed and contained.
local function runBuilder(src, fn, ...)
	local ok, result = xpcall(fn, debug.traceback, ...)
	if ok then return true, result end
	ErrorNoHalt("[Pinned Panels] " .. src .. ": " .. tostring(result) .. "\n")
	return false, result
end

-- A ControlPanel like the spawn menu's, headerless, inside a throttled scroll panel.
function Sources.ControlPanel(parent)
	local scroll = vgui.Create("PinnedPanelsScroll", parent)
	scroll:Dock(FILL)
	local cp = scroll:Add("ControlPanel")
	cp:Dock(TOP)
	cp:SetAutoSize(true)
	if PP.Compat.Header(cp) then
		PP.Compat.Header(cp):SetVisible(false)
		cp:SetHeaderHeight(0)
	end
	return scroll, cp
end

local controlPanel = Sources.ControlPanel

-- The same ControlPanel + FillViaTable the spawn menu uses.
-- A tab that only says why it is empty.
local function noticePage(parent, text)
	local scroll = vgui.Create("PinnedPanelsScroll", parent)
	scroll:Dock(FILL)
	local label = scroll:Add("DLabel")
	label:SetText(text)
	label:SetWrap(true)
	label:SetAutoStretchVertical(true)
	label:Dock(TOP)
	label:DockMargin(8, 8, 8, 8)
	label:SetTextColor(PP.Theme.textMuted)
	return scroll
end

-- Some tools keep hold of the first control panel they are given and fill that one from then on
-- (Falco's Prop Protection: `AdminPanel = AdminPanel or Panel`). Removing ours leaves them holding
-- nothing, and their page errors from then on, in the spawn menu as well, until the map changes. So a
-- page whose builder still refers to our panel isn't removed with its tab: it is hidden, and shown
-- again wherever the tool is next pinned.
Sources.kept = Sources.kept or {} -- key -> the scroll panel holding the page
local MAX_UPVALUES = PP.Config.MAX_UPVALUES

local function builderKeepsPanel(fn, panel)
	if not debug.getupvalue then return false end
	for i = 1, MAX_UPVALUES do
		local ok, name, v = pcall(debug.getupvalue, fn, i)
		if not ok or name == nil then break end
		if v == panel then return true end
	end
	return false
end

local function buildTool(sourceEntry, parent)
	if not isfunction(sourceEntry.item.CPanelFunction) then return noticePage(parent, PP.L("pin.no_cp")) end

	local kept = Sources.kept[sourceEntry.key]
	if IsValid(kept) then
		kept:SetParent(parent)
		kept:Dock(FILL)
		kept:SetVisible(true)
		return kept
	end

	local scroll, cp = controlPanel(parent)
	local before = #cp:GetChildren()
	local ok = runBuilder(sourceEntry.key, cp.FillViaTable, cp,
		{ Text = sourceEntry.item.Text, ControlPanelBuildFunction = sourceEntry.item.CPanelFunction })
	if not ok then
		scroll:Remove()
		return nil
	end
	if #cp:GetChildren() <= before then
		Sources.WithControlPanelFallback(sourceEntry.name, cp, function() hook.Run("PostReloadToolsMenu") end)
	end
	if builderKeepsPanel(sourceEntry.item.CPanelFunction, cp) then
		Sources.kept[sourceEntry.key] = scroll
		-- The active-tool window builds this page too, under its own source: Unbuild finds it by this.
		scroll.ppKeptKey = sourceEntry.key
	end
	return scroll
end

-- A post-process entry's cpanel fills a control panel, as its spawn-menu icon does.
local function buildPostProcess(sourceEntry, parent)
	local scroll, cp = controlPanel(parent)
	if not runBuilder(sourceEntry.key, sourceEntry.cpanel, cp) then
		scroll:Remove()
		return nil
	end
	return scroll
end

-- The active tool window builds the current tool's panel; the desktop rebuilds it when the tool changes.
local function buildActive(_, parent)
	local tool = Sources.ActiveTool()
	if not tool then return noticePage(parent, PP.L("active.none")) end
	return buildTool(tool, parent)
end

local BUILDERS = { tool = buildTool, postprocess = buildPostProcess, active = buildActive }

-- The spawn menu's own page for a content tab, found by the tab's name.
local function ownPage(sourceEntry)
	for _, item in pairs(PP.Compat.Items(PP.Compat.CreationMenu()) or {}) do
		if istable(item) and IsValid(item.Panel)
			and (item.Name == sourceEntry.name
				or (IsValid(item.Tab) and item.Tab:GetText() == language.GetPhrase((sourceEntry.name:gsub("^#", ""))))) then
			return item.Panel
		end
	end
end

-- A tab that is made to exist once: the copy we just built took the tab's console commands away
-- from the spawn menu's. So the commands go back to the spawn menu's, our copy is unpinned and
-- the spawn menu's own page is pinned where it was. Next frame: this runs while the copy is being built.
Sources.single = Sources.single or {} -- key -> true, for the session: pinned as the spawn menu's own from then on
local function pinSpawnMenuPageInstead(sourceEntry, commands)
	local list = concommand.GetTable()
	for name, fn in pairs(commands) do
		if list[name] ~= fn then list[name] = fn end
	end
	Sources.single[sourceEntry.key] = true
	PP.Util.NextFrame(nil, function()
		local record, i = PP.Layout.Find(sourceEntry.key)
		local page = ownPage(sourceEntry)
		if not record or not IsValid(page) or PP.Recipes.Owner(page) then return end
		local x, y, w, h = record.x, record.y, record.w, record.h
		PP.Layout.UnpinTab(record.id, i)
		local id = PP.Recipes.Take(page, g_SpawnMenu, "part", { kind = "watch" })
		if id then PP.Layout.SetGeometry(id, x, y, w, h) end
		PP.Notify("done", PP.L("source.single", Sources.Title(sourceEntry.key)))
	end)
end

-- Pins the spawn menu's own page for a content tab known to exist once, or brings its window up.
-- Returns the window id, or nil when the page can't be found (then a copy is built as before).
function Sources.PinOwn(key)
	local sourceEntry = Sources.catalogue[key]
	local page = sourceEntry and ownPage(sourceEntry)
	if not IsValid(page) then return nil end
	local embedEntry = PP.Embed.byPanel[page]
	if embedEntry then
		local record = PP.Layout.Find(embedEntry.box.src)
		if record then
			PP.Desktop.RestoreAndFront(record.id)
			return record.id
		end
	end
	return PP.Recipes.Take(page, g_SpawnMenu, "part", { kind = "watch" })
end

-- Each call returns a new, independent container, except for a tab made to exist once (pinOwn).
local function buildCreation(sourceEntry, parent)
	local commands = {}
	for name, fn in pairs(concommand.GetTable()) do commands[name] = fn end
	local ok, panel = runBuilder(sourceEntry.key, sourceEntry.fn)
	for name, fn in pairs(concommand.GetTable()) do
		if commands[name] and commands[name] ~= fn then
			pinSpawnMenuPageInstead(sourceEntry, commands)
			break
		end
	end
	if not ok then return nil end
	if not IsValid(panel) then
		ErrorNoHalt("[Pinned Panels] " .. sourceEntry.key .. ": the content tab returned no panel\n")
		return nil
	end
	panel:SetParent(parent)
	panel:Dock(FILL)
	panel:SetMouseInputEnabled(true)
	return panel
end

-- Fills parent with src's content. Returns the content panel, or nil if src is unavailable or failed.
function Sources.Build(src, parent)
	if adopted(src) then return PP.Embed.Build(src, parent) end
	if quick(src) then return PP.Quick.Build(src, parent) end
	local sourceEntry = Sources.catalogue[src]
	if not sourceEntry then return nil end
	return (BUILDERS[sourceEntry.kind] or buildCreation)(sourceEntry, parent)
end

-- Before a tab host clears or removes its content: an embedded panel's box goes back to Embed, since
-- other addons' panels are never removed with our controls.
function Sources.Unbuild(src, content)
	if adopted(src) then return PP.Embed.Unbuild(src, content) end
	-- A page its tool holds on to is taken out before the host clears itself (see Sources.kept). It is
	-- known by the page, not by src: the active-tool window holds it under "active:tool".
	if IsValid(content) and content.ppKeptKey and Sources.kept[content.ppKeptKey] == content then
		content:SetVisible(false)
		content:SetParent(nil)
	end
end

-- "Equip" only ever runs a tool that resolved in the live catalogue.
function Sources.CanEquip(src)
	local sourceEntry = Sources.catalogue[src]
	return sourceEntry ~= nil and sourceEntry.kind == "tool" and isstring(sourceEntry.item.Command)
		and sourceEntry.item.Command ~= ""
end

-- The tool gun mode a tab is about, for server restrictions: a tool, or the active tool, never an
-- option page.
function Sources.ToolName(src)
	local sourceEntry = src == Sources.ACTIVE and Sources.ActiveTool() or Sources.catalogue[src]
	if sourceEntry and Sources.CanEquip(sourceEntry.key) then return sourceEntry.name end
end

function Sources.Equip(src)
	if not Sources.CanEquip(src) then return false end
	spawnmenu.ActivateTool(Sources.catalogue[src].name)
	return true
end
