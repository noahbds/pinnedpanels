-- The layout document: windows holding 1..N tabs. Layout is its only writer: every operation
-- validates, mutates, marks storage dirty and queues PinnedPanelsChanged(kind, id), flushed once per frame.
-- Each frame with changes is one undo step.

local PP = PinnedPanels
PP.Layout = PP.Layout or {}
local Layout, Geom, Util = PP.Layout, PP.Geom, PP.Util

local Limits = PP.Limits
local DEFAULT_W, DEFAULT_H = Limits.DEFAULT_W, Limits.DEFAULT_H
local SPAWN_X, SPAWN_Y = 120, 120
local SPLIT_OFFSET = 30
local MIN_W, MIN_H = Limits.MIN_W, Limits.MIN_H
local MAX_TABS = Limits.MAX_TABS
local CLOSED_MAX = 15
local ARRANGE_MARGIN = 8
-- The smallest a window is made when the screen is tiled with more windows than fit at their sizes.
local TILE_MIN_W, TILE_MIN_H = 200, 160
local KIND_ORDER = { windows = 1, tabs = 2, state = 3, geometry = 4, style = 5 }
local UNDO_MAX = 50
local QUICK_H = 220
local MAX_CONTROLS = Limits.MAX_CONTROLS

-- "Recently closed" lives for the session only and survives pinnedpanels_reload.
Layout.recentlyClosed = Layout.recentlyClosed or Layout.closed or {} -- (named "closed" before 2.1)
Layout.closed = nil

-- The document outlives a reload of this file on its own (the game refreshes a file that was just
-- edited): it is the player's layout. Starting empty here would leave the desktop without a window,
-- and have the next save write that emptiness over the real one. Layout.Document is still the last
-- load's at this point, and hands over what it had.
local doc = Layout.Document and Layout.Document() or { v = 2, windows = {}, nextId = 1 }
local byId = {}
for _, record in ipairs(doc.windows) do byId[record.id] = record end
local bySrc -- src -> window, rebuilt lazily after tab changes

-- ── Change events ───────────────────────────────────────────

local pending, queued = {}, false

-- Undo: the first change in a frame pushes the document as it was when the last frame's changes
-- were flushed (stable), so a drag, a merge or "unpin all" is one step. Loading, refitting to the screen
-- and undo itself happen quietly and push nothing.
local undo, redo = {}, {}
local stable, stepOpen, quiet = nil, false, 0
-- A gesture that changes the same thing frame after frame (dragging a colour) is one step: a change
-- made with the same stepKey as the last step's, within STEP_MERGE seconds of it, continues that step.
local STEP_MERGE = 1
local lastStepKey, lastStepAt = nil, 0
local snapshot -- a local of this file: the document as undo keeps it, defined with the helpers below
-- A snapshot copies only the windows that changed since the one before; the others are the same copies
-- again. Copying all sixty windows of a big layout took 5 ms, on every frame a colour was dragged.
-- The copies are never written to: undo and redo copy what they put back (restore).
local snapshotCopies, changedSinceSnapshot, allChanged = {}, {}, true

function Layout.FlushChanges()
	queued = false
	stepOpen = false
	stable = snapshot()
	local list = {}
	for _, event in pairs(pending) do list[#list + 1] = event end
	pending = {}
	table.sort(list, function(a, b)
		if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
		return (a.id or "") < (b.id or "")
	end)
	for _, event in ipairs(list) do hook.Run("PinnedPanelsChanged", event.kind, event.id) end
	-- Once per frame's worth of changes, for what only needs doing once however many there were.
	hook.Run("PinnedPanelsFlushed")
end

-- id nil means "every window".
local function noteChange(kind, id, noSave, stepKey)
	if not noSave then PP.Storage.MarkDirty() end
	if not noSave and quiet == 0 and not stepOpen and stable then
		stepOpen = true
		local now = RealTime()
		local continues = stepKey ~= nil and stepKey == lastStepKey and now - lastStepAt < STEP_MERGE
		if not continues then
			undo[#undo + 1] = stable
			if #undo > UNDO_MAX then table.remove(undo, 1) end
			redo = {}
		end
		lastStepKey, lastStepAt = stepKey, now
	end
	if kind == "windows" or kind == "tabs" then bySrc = nil end
	if id then changedSinceSnapshot[id] = true else allChanged = true end
	local key = kind .. ":" .. (id or "*")
	if pending[key] then return end
	pending[key] = { kind = kind, id = id }
	if not queued then
		queued = true
		Util.NextFrame(nil, Layout.FlushChanges)
	end
end

-- ── Reading ─────────────────────────────────────────────────

function Layout.Document() return doc end

function Layout.Windows() return doc.windows end

function Layout.Get(id) return byId[id] end

-- The window holding src, and the tab's index in it.
function Layout.Find(src)
	if not bySrc then
		bySrc = {}
		for _, record in ipairs(doc.windows) do
			for _, tab in ipairs(record.tabs) do bySrc[tab.src] = record end
		end
	end
	local record = bySrc[src]
	if not record then return nil end
	for i, tab in ipairs(record.tabs) do
		if tab.src == src then return record, i end
	end
end

-- Custom titles win over the source's localized one; an adopted panel is named by its signature.
function Layout.TabTitle(tab)
	if tab.title then return tab.title end
	if tab.adopt then return PP.Embed.LiveTitle(tab.src) or PP.Recipes.PinTitle(tab.adopt) end
	return PP.Sources.Title(tab.src)
end

-- What a window is, for an icon and a word: "group" (named, or several tabs), else its one tab's kind
-- ("tool", "creation", "adopt", …).
function Layout.Kind(record)
	if record.title or #record.tabs > 1 then return "group" end
	return record.tabs[1] and PP.Src.Kind(record.tabs[1].src) or "tool"
end

function Layout.Title(record)
	if record.title then return record.title end
	local tab = record.tabs[record.active] or record.tabs[1]
	return tab and Layout.TabTitle(tab) or ""
end

-- ── Helpers ─────────────────────────────────────────────────

local function deepCopy(t)
	if type(t) ~= "table" then return t end
	local c = setmetatable({}, getmetatable(t))
	for k, v in pairs(t) do c[k] = deepCopy(v) end
	return c
end

snapshot = function()
	local windows, copies = {}, {}
	for i, record in ipairs(doc.windows) do
		local copy = not allChanged and not changedSinceSnapshot[record.id] and snapshotCopies[record.id]
		copy = copy or deepCopy(record)
		windows[i], copies[record.id] = copy, copy
	end
	snapshotCopies, changedSinceSnapshot, allChanged = copies, {}, false
	return { windows = windows, nextId = doc.nextId }
end

local function withoutUndo(fn, ...)
	quiet = quiet + 1
	local ok, err = pcall(fn, ...)
	quiet = quiet - 1
	if not ok then error(err, 0) end
end

-- Every window that has a place, minimized ones too: a new window keeps off where they come back.
local function occupiedRects()
	local rects = {}
	for _, record in ipairs(doc.windows) do
		if #record.tabs > 0 then rects[#rects + 1] = record end
	end
	return rects
end

local function findFreeRect(w, h, px, py)
	local ux, uy, uw, uh = Geom.Usable()
	w, h = math.min(w, uw), math.min(h, uh)
	local x, y = Geom.FreeSpot(w, h, occupiedRects(), px, py, ux, uy, uw, uh)
	return x, y, w, h
end

local function addWindow(record)
	record.id = "w" .. doc.nextId
	doc.nextId = doc.nextId + 1
	doc.windows[#doc.windows + 1] = record
	byId[record.id] = record
	noteChange("windows", record.id)
	return record
end

local function newWindow(tabs, x, y, w, h, title)
	return addWindow({
		tabs = tabs,
		active = 1,
		x = x,
		y = y,
		w = w,
		h = h,
		state = PP.State.NORMAL,
		title = title,
		locked = false,
		filterBar = false,
		fitHeight = false,
		colors = {},
	})
end

local function removeWindow(record)
	for i, other in ipairs(doc.windows) do
		if other == record then
			table.remove(doc.windows, i)
			break
		end
	end
	byId[record.id] = nil
	noteChange("windows", record.id)
end

local function pushClosed(record)
	local stack = Layout.recentlyClosed
	stack[#stack + 1] = deepCopy(record)
	while #stack > CLOSED_MAX do table.remove(stack, 1) end
end

local function setRecordRect(record, x, y, w, h)
	if record.x == x and record.y == y and record.w == w and record.h == h then return false end
	record.x, record.y, record.w, record.h = x, y, w, h
	noteChange("geometry", record.id)
	return true
end

-- The window takes the active tab's remembered size, except while maximized.
local function applyTabSize(record)
	local tab = record.tabs[record.active]
	if not tab or not tab.size or record.state == PP.State.MAXIMIZED then return end
	setRecordRect(record, Geom.Fit(record.x, record.y, tab.size.w, tab.size.h, Geom.Usable()))
end

-- Keeps the active tab pointing at the same tab after tab i was removed.
local function keepActiveAfterRemoving(record, i)
	if i < record.active then
		record.active = record.active - 1
	elseif i == record.active then
		record.active = math.Clamp(record.active, 1, math.max(#record.tabs, 1))
		applyTabSize(record)
	end
end

local function cleanTitle(title)
	if not isstring(title) then return nil end
	title = string.Trim(title)
	if title == "" then return nil end
	return Util.Truncate(title, Limits.MAX_TITLE)
end

-- ── Lifecycle ───────────────────────────────────────────────

-- Takes a sanitized document (or nil for a fresh one), rescaling it if it was saved at another resolution.
function Layout.Load(loaded)
	doc = loaded or { v = 2, windows = {}, nextId = 1 }
	byId, bySrc = {}, nil
	allChanged = true
	for _, record in ipairs(doc.windows) do byId[record.id] = record end
	local screen = doc.screen
	doc.screen = { w = ScrW(), h = ScrH() }
	if screen and (screen.w ~= ScrW() or screen.h ~= ScrH()) then
		withoutUndo(Layout.RescaleAll, screen.w, screen.h)
	else
		withoutUndo(Layout.Refit)
	end
	undo, redo, stepOpen = {}, {}, false
	stable = snapshot()
	noteChange("windows", nil, true)
end

-- Puts a saved state back. Ids only go forward, so a window control never meets another window's id.
local function restore(state)
	withoutUndo(function()
		-- A copy: the state's windows are shared with other undo steps, and the document is written to.
		doc.windows, doc.nextId = deepCopy(state.windows), math.max(doc.nextId, state.nextId)
		allChanged = true
		byId, bySrc = {}, nil
		for _, record in ipairs(doc.windows) do byId[record.id] = record end
		Layout.Refit()
		noteChange("windows")
	end)
	stable = snapshot()
end

function Layout.CanUndo() return #undo > 0 end

function Layout.CanRedo() return #redo > 0 end

function Layout.Undo()
	local state = table.remove(undo)
	if not state then return false end
	redo[#redo + 1] = snapshot()
	restore(state)
	return true
end

function Layout.Redo()
	local state = table.remove(redo)
	if not state then return false end
	undo[#undo + 1] = snapshot()
	restore(state)
	return true
end

-- Replaces the whole document (an import or its undo) and saves it. The write keeps the previous file as
-- the backup.
function Layout.Replace(newDoc)
	PP.Storage.Flush() -- pending changes reach the file first, so the backup is the layout as it was
	-- The new document's windows and "adopt:<n>" tabs are other panels, even with the same ids.
	PP.Embed.ReleaseAll()
	Layout.Load(newDoc)
	PP.Storage.MarkDirty()
end

-- ── Pinning ─────────────────────────────────────────────────

-- Pins src in a new window, or brings back the window that already has it.
-- Returns the window id and whether it already existed.
function Layout.Pin(src, w, h)
	local record, i = Layout.Find(src)
	if record then
		Layout.Restore(record.id)
		Layout.Activate(record.id, i)
		return record.id, true
	end
	local x, y
	x, y, w, h = findFreeRect(w or DEFAULT_W, h or DEFAULT_H, SPAWN_X, SPAWN_Y)
	return newWindow({ { src = src } }, x, y, w, h).id, false
end

-- Removes a whole window; it comes back as one "recently closed" entry.
function Layout.Unpin(id)
	local record = byId[id]
	if not record then return false end
	if #record.tabs > 0 then pushClosed(record) end
	removeWindow(record)
	return true
end

-- Removes one tab. The last tab takes the window with it unless keepEmpty (named groups).
function Layout.UnpinTab(id, i, keepEmpty)
	local record = byId[id]
	local tab = record and record.tabs[i]
	if not tab then return false end
	if #record.tabs == 1 and not keepEmpty then return Layout.Unpin(id) end
	local closed = deepCopy(record)
	closed.tabs, closed.active, closed.title = { deepCopy(tab) }, 1, nil
	pushClosed(closed)
	table.remove(record.tabs, i)
	keepActiveAfterRemoving(record, i)
	noteChange("tabs", id)
	return true
end

-- Reopens the most recently closed window, minus tabs that were pinned again since.
function Layout.Reopen()
	local stack = Layout.recentlyClosed
	while #stack > 0 do
		local record = table.remove(stack)
		local tabs = {}
		for _, tab in ipairs(record.tabs) do
			if not Layout.Find(tab.src) then tabs[#tabs + 1] = tab end
		end
		if #tabs > 0 then
			if record.state == PP.State.MAXIMIZED and record.restore then
				record.x, record.y, record.w, record.h = record.restore.x, record.restore.y, record.restore.w,
					record.restore.h
			end
			record.tabs, record.state, record.restore = tabs, PP.State.NORMAL, nil
			record.active = math.Clamp(record.active, 1, #tabs)
			record.x, record.y, record.w, record.h = Geom.Fit(record.x, record.y, record.w, record.h, Geom.Usable())
			if record.quickKey then
				for _, other in ipairs(doc.windows) do
					if other.quickKey == record.quickKey then record.quickKey = nil end
				end
			end
			return addWindow(record).id
		end
	end
end

-- Moves tab i of fromId to toIndex in toId: a reorder when toId == fromId, a merge into another
-- window, or a split into a new window when toId is nil. Merging never nests windows.
-- Returns the id of the window that now holds the tab.
function Layout.MoveTab(fromId, i, toId, toIndex)
	local from = byId[fromId]
	local tab = from and from.tabs[i]
	if not tab then return nil end

	if toId == fromId then
		toIndex = math.Clamp(toIndex or #from.tabs, 1, #from.tabs)
		if toIndex ~= i then
			local activeTab = from.tabs[from.active]
			table.remove(from.tabs, i)
			table.insert(from.tabs, toIndex, tab)
			for j, t in ipairs(from.tabs) do
				if t == activeTab then from.active = j end
			end
			noteChange("tabs", fromId)
		end
		return fromId
	end

	local to = toId and byId[toId]
	if toId and not to then return nil end
	-- A window holds MAX_TABS at most: the file would drop the rest when it is loaded.
	if to and #to.tabs >= MAX_TABS then return nil end

	-- The tab remembers the size it had so it can have it again.
	if i == from.active or not tab.size then tab.size = { w = from.w, h = from.h } end
	table.remove(from.tabs, i)

	if to then
		toIndex = math.Clamp(toIndex or #to.tabs + 1, 1, #to.tabs + 1)
		table.insert(to.tabs, toIndex, tab)
		if #to.tabs == 1 then
			to.active = 1
			applyTabSize(to)
		elseif toIndex <= to.active then
			to.active = to.active + 1
		end
		noteChange("tabs", toId)
	else
		local x, y, w, h = findFreeRect(tab.size.w, tab.size.h, from.x + SPLIT_OFFSET, from.y + SPLIT_OFFSET)
		to = newWindow({ tab }, x, y, w, h)
	end

	-- An emptied window goes away unless it is a named group; one tab left keeps the window.
	if #from.tabs == 0 and not from.title then
		removeWindow(from)
	else
		keepActiveAfterRemoving(from, i)
		noteChange("tabs", fromId)
	end
	return to.id
end

function Layout.Activate(id, i)
	local record = byId[id]
	if not record or not record.tabs[i] or record.active == i then return false end
	if record.state ~= PP.State.MAXIMIZED then record.tabs[record.active].size = { w = record.w, h = record.h } end
	record.active = i
	applyTabSize(record)
	noteChange("tabs", id)
	return true
end

-- Moves every tab of fromId into toId, in order; fromId disappears unless it is a named group. toId
-- must be a window: with nil, MoveTab would split each tab into a window of its own. A window holds
-- MAX_TABS at most, so the tabs that don't fit stay where they were. Returns whether all of them moved.
function Layout.MoveAllTabs(fromId, toId)
	if not toId then return false end
	local from = byId[fromId]
	while from and #from.tabs > 0 and byId[fromId] do
		if not Layout.MoveTab(fromId, 1, toId) then return false end
	end
	return true
end

-- An empty named window that shows only in the Pinned list until it gets a tab.
function Layout.NewGroup(title)
	title = cleanTitle(title)
	if not title then return nil end
	local groups = 0
	for _, other in ipairs(doc.windows) do
		if other.title then groups = groups + 1 end
	end
	local x, y, w, h = findFreeRect(DEFAULT_W, DEFAULT_H, SPAWN_X, SPAWN_Y)
	local record = newWindow({}, x, y, w, h, title)
	-- New named groups take the next accent in turn (Theme.GROUP_ACCENTS).
	local accents = PP.Theme.GROUP_ACCENTS
	local accent = accents[groups % #accents + 1]
	record.accent = Color(accent.r, accent.g, accent.b, accent.a)
	return record.id
end

-- Every tab but the first goes to its own window; the first keeps this one, no longer a group.
function Layout.Dissolve(id)
	local record = byId[id]
	if not record then return false end
	for i = #record.tabs, 2, -1 do Layout.MoveTab(id, i, nil) end
	if #record.tabs == 0 then return Layout.Unpin(id) end
	record.title, record.accent = nil, nil
	noteChange("style", id)
	return true
end

-- Unpins every tab. A named group stays as an empty group; anything else goes away. Either way the
-- tabs come back as one "recently closed" entry.
function Layout.ClearTabs(id)
	local record = byId[id]
	if not record or #record.tabs == 0 then return false end
	if not record.title then return Layout.Unpin(id) end
	pushClosed(record)
	record.tabs, record.active = {}, 1
	noteChange("tabs", id)
	return true
end

-- ── Adopted panels ────────────────────────────────────
-- A panel another addon made, embedded whole ("embed") or as a part of its window ("part"): it lives in
-- a tab like any source. Its tab is "adopt:<n>" and carries the adopt record.

local ADOPT_FIELDS = {
	mode = true,
	signature = true,
	recipe = true,
	needsKeyboard = true,
	autoOpen = true,
	autoFails = true
}

-- A new window holding one adopted tab. Returns the window id and the tab's src.
function Layout.PinAdopted(adopt, x, y, w, h)
	local n = doc.nextId
	while Layout.Find(PP.Src.Make("adopt", n)) do n = n + 1 end
	doc.nextId = n
	local src = PP.Src.Make("adopt", n)
	x, y, w, h = Geom.Fit(math.Round(x), math.Round(y), math.max(math.Round(w), MIN_W), math.max(math.Round(h), MIN_H),
		Geom.Usable())
	local record = newWindow({ { src = src, adopt = adopt } }, x, y, w, h)
	return record.id, src
end

-- Changes fields of tab i's adopt record.
function Layout.SetAdopt(id, i, fields)
	local record = byId[id]
	local tab = record and record.tabs[i]
	if not (tab and tab.adopt) then return false end
	local before = util.TableToJSON(tab.adopt)
	for k, v in pairs(fields) do
		if ADOPT_FIELDS[k] then tab.adopt[k] = v end
	end
	-- Reopening at join is on unless turned off. Turned off, it was for the opener the pin had:
	-- another one starts again, on.
	if fields.recipe and fields.autoOpen == nil then tab.adopt.autoOpen, tab.adopt.autoFails = nil, nil end
	if tab.adopt.autoOpen ~= false then tab.adopt.autoOpen = nil end
	if tab.adopt.autoFails == 0 then tab.adopt.autoFails = nil end
	if util.TableToJSON(tab.adopt) ~= before then noteChange("style", id) end
	return true
end

-- ── Quick controls ────────────────────────────────────
-- A "quick:<n>" tab holds single controls taken from control panels: tab.controls = { control, … }.

-- Adds a control to tab i of window id, or to a new Quick Controls window when id is nil. A convar is
-- never there twice. Returns the window id.
function Layout.AddControl(id, i, control)
	if not id then
		local n = doc.nextId
		while Layout.Find(PP.Src.Make("quick", n)) do n = n + 1 end
		doc.nextId = n
		local x, y, w, h = findFreeRect(DEFAULT_W, QUICK_H, SPAWN_X, SPAWN_Y)
		return newWindow({ { src = PP.Src.Make("quick", n), controls = { control } } }, x, y, w, h).id
	end
	local record = byId[id]
	local tab = record and record.tabs[i]
	if not (tab and tab.controls) then return nil end
	for _, c in ipairs(tab.controls) do
		if c.convar == control.convar then return id end
	end
	if #tab.controls >= MAX_CONTROLS then return nil end
	tab.controls[#tab.controls + 1] = control
	noteChange("tabs", id)
	return id
end

-- Removes control ci; the last one takes its tab with it.
function Layout.RemoveControl(id, i, ci)
	local record = byId[id]
	local tab = record and record.tabs[i]
	if not (tab and tab.controls and tab.controls[ci]) then return false end
	if #tab.controls == 1 then return Layout.UnpinTab(id, i) end
	table.remove(tab.controls, ci)
	noteChange("tabs", id)
	return true
end

-- ── Window state ────────────────────────────────────────────

function Layout.Minimize(id)
	local record = byId[id]
	if not record or record.state == PP.State.MINIMIZED then return false end
	record.state = PP.State.MINIMIZED
	noteChange("state", id)
	return true
end

-- Back from minimized, to maximized if it was maximized before.
function Layout.Restore(id)
	local record = byId[id]
	if not record or record.state ~= PP.State.MINIMIZED then return false end
	if record.restore then
		record.state = PP.State.MAXIMIZED
		setRecordRect(record, Geom.Usable())
	else
		record.state = PP.State.NORMAL
	end
	noteChange("state", id)
	return true
end

-- Roll-up: a normal window shrinks to its header and keeps its size for when it unrolls.
function Layout.ToggleRoll(id)
	local record = byId[id]
	if not record then return false end
	if record.state == PP.State.ROLLED then
		record.state = PP.State.NORMAL
	elseif record.state == PP.State.NORMAL then
		record.state = PP.State.ROLLED
	else
		return false
	end
	noteChange("state", id)
	return true
end

-- Maximize fills the usable area; the crop is kept on the tab and suspended by the window.
function Layout.ToggleMaximize(id)
	local record = byId[id]
	if not record or record.locked or record.state == PP.State.MINIMIZED then return false end
	if record.state == PP.State.MAXIMIZED then
		local r = record.restore or record
		record.state, record.restore = PP.State.NORMAL, nil
		setRecordRect(record, Geom.Fit(r.x, r.y, r.w, r.h, Geom.Usable()))
	else
		record.restore = { x = record.x, y = record.y, w = record.w, h = record.h }
		record.state = PP.State.MAXIMIZED
		setRecordRect(record, Geom.Usable())
	end
	noteChange("state", id)
	return true
end

-- A user move or resize. Locked windows refuse unless force (auto-size may resize them).
-- Moving a maximized window makes it a normal one at the new geometry.
function Layout.SetGeometry(id, x, y, w, h, force)
	local record = byId[id]
	if not record or (record.locked and not force) then return false end
	w, h = math.max(math.Round(w), MIN_W), math.max(math.Round(h), MIN_H)
	x, y, w, h = Geom.Fit(math.Round(x), math.Round(y), w, h, Geom.Usable())
	if record.state == PP.State.MAXIMIZED then
		record.state, record.restore = PP.State.NORMAL, nil
		noteChange("state", id)
	end
	setRecordRect(record, x, y, w, h)
	if #record.tabs > 1 then record.tabs[record.active].size = { w = record.w, h = record.h } end
	return true
end

local function setFlag(field, kind)
	return function(id, value)
		local record = byId[id]
		if not record then return false end
		value = value == true
		if record[field] ~= value then
			record[field] = value
			noteChange(kind, id)
		end
		return true
	end
end

Layout.SetLocked = setFlag("locked", "state")
Layout.SetFilterBar = setFlag("filterBar", "style")
-- Kept as tall as its content while it changes (window.lua, KeepFitted).
Layout.SetFitHeight = setFlag("fitHeight", "style")

-- What a window shows with: nil (always), or one or both of "contextmenu" (while the C menu is open)
-- and "toolgun" (while the tool gun is out), joined by "+" in this order: "contextmenu+toolgun". It
-- shows while any of them is there (Desktop.Shown).
Layout.SHOW_WITH = { "contextmenu", "toolgun" }
local SHOW_WITH_KNOWN = { contextmenu = true, toolgun = true }

-- The set of what value says, ignoring anything unknown.
function Layout.ParseShowWith(value)
	local set = {}
	if isstring(value) then
		for what in value:gmatch("[^+]+") do
			if SHOW_WITH_KNOWN[what] then set[what] = true end
		end
	end
	return set
end

-- A set as it is stored, always in the same order; nil when it is empty.
function Layout.ShowWithString(set)
	local parts = {}
	for _, what in ipairs(Layout.SHOW_WITH) do
		if set[what] then parts[#parts + 1] = what end
	end
	return #parts > 0 and table.concat(parts, "+") or nil
end

function Layout.ShowsWith(record, what)
	return Layout.ParseShowWith(record.showWith)[what] == true
end

function Layout.SetShowWith(id, value)
	local record = byId[id]
	if not record then return false end
	value = Layout.ShowWithString(Layout.ParseShowWith(value))
	if record.showWith == value then return true end
	record.showWith = value
	noteChange("state", id)
	return true
end

-- Turns one of them on or off, leaving the other as it is.
function Layout.ToggleShowWith(id, what)
	local record = byId[id]
	if not record or not SHOW_WITH_KNOWN[what] then return false end
	local set = Layout.ParseShowWith(record.showWith)
	set[what] = not set[what] or nil
	return Layout.SetShowWith(id, Layout.ShowWithString(set))
end

-- nil follows the idleOpacity setting.
function Layout.SetOpacity(id, frac)
	local record = byId[id]
	if not record then return false end
	frac = Util.Finite(frac) and math.Clamp(frac, 0, 1) or nil
	if record.opacity == frac then return true end
	record.opacity = frac
	noteChange("style", id)
	return true
end

-- colors = { bg?, header?, text? }; missing entries follow the settings. dragging: one of a stream of
-- changes (a colour mixer being dragged), which together make one undo step.
function Layout.SetColors(id, colors, dragging)
	local record = byId[id]
	if not record then return false end
	local old = record.colors
	if old.bg == colors.bg and old.header == colors.header and old.text == colors.text then return true end
	record.colors = { bg = colors.bg, header = colors.header, text = colors.text }
	noteChange("style", id, false, dragging and "colors:" .. id or nil)
	return true
end

function Layout.SetAccent(id, color)
	local record = byId[id]
	if not record then return false end
	if record.accent == color then return true end
	record.accent = color
	noteChange("style", id)
	return true
end

-- Renames tab i, or the window when i is nil. A single-tab window's name belongs to its tab so it
-- travels with it; an empty name goes back to the localized default.
function Layout.Rename(id, i, title)
	local record = byId[id]
	if not record then return false end
	title = cleanTitle(title)
	if not i and #record.tabs == 1 then i = 1 end
	if i then
		if not record.tabs[i] then return false end
		record.tabs[i].title = title
	elseif title or #record.tabs > 0 then
		record.title = title
	else
		return false -- an empty group needs its name
	end
	noteChange("style", id)
	return true
end

-- One window per quick key; KEY_NONE or nil clears it.
function Layout.SetQuickKey(id, key)
	local record = byId[id]
	if not record then return false end
	if key == KEY_NONE then key = nil end
	if key then
		for _, other in ipairs(doc.windows) do
			if other ~= record and other.quickKey == key then
				other.quickKey = nil
				noteChange("style", other.id)
			end
		end
	end
	record.quickKey = key
	noteChange("style", id)
	return true
end

-- crop = { l, t, r, b } insets in content pixels, or nil.
function Layout.SetCrop(id, i, crop)
	local record = byId[id]
	local tab = record and record.tabs[i]
	if not tab then return false end
	if crop then
		local function inset(v)
			v = tonumber(v)
			return Util.Finite(v) and math.max(0, math.Round(v)) or 0
		end
		local l, t, r, b = inset(crop.l), inset(crop.t), inset(crop.r), inset(crop.b)
		crop = l + t + r + b > 0 and { l = l, t = t, r = r, b = b } or nil
	end
	tab.crop = crop
	noteChange("tabs", id)
	return true
end

-- ── Whole layout ────────────────────────────────────────────

-- Tiles visible, unlocked windows from the top-left, sorted by title. At their own sizes, in
-- rows, when they all fit that way. When they don't, in an even grid, each shrunk to its cell: the grid
-- with the roomiest cells that still holds them all. And when there are more than even the smallest
-- cells can hold, the grid takes as many as it can and the rest are minimized, to the taskbar.
-- skip(record): windows to leave alone. Returns "rows" or "grid", and how many were minimized.
-- The windows at their own sizes, in rows from the top-left, if they all fit that way. Returns
-- whether they did; nothing moves when they don't.
local function arrangeInRows(list, ux, uy, uw, uh, m)
	local spots = {}
	local x, y, rowH = ux + m, uy + m, 0
	for i, record in ipairs(list) do
		local w, h = math.min(record.w, uw - m * 2), math.min(record.h, uh - m * 2)
		if x + w + m > ux + uw and x > ux + m then
			x, y, rowH = ux + m, y + rowH + m, 0
		end
		if y + h + m > uy + uh then return false end
		spots[i] = { x, y, w, h }
		x = x + w + m
		rowH = math.max(rowH, h)
	end
	for i, record in ipairs(list) do setRecordRect(record, spots[i][1], spots[i][2], spots[i][3], spots[i][4]) end
	return true
end

-- The windows in an even grid, each shrunk to its cell. Among the column counts that hold every
-- window in cells no smaller than the smallest tile, the one whose cells come closest to a window's
-- usual shape; with too many for any, the smallest tiles, and the rest minimized. Returns how many
-- were minimized.
local function arrangeInGrid(list, ux, uy, uw, uh, m)
	local n = #list
	local function cells(cols, rows)
		return math.floor((uw - m) / cols) - m, math.floor((uh - m) / rows) - m
	end
	local cols, rows, cw, ch, best
	for c = 1, n do
		local r = math.ceil(n / c)
		local w, h = cells(c, r)
		if w >= TILE_MIN_W and h >= TILE_MIN_H then
			local score = math.min(w / DEFAULT_W, h / DEFAULT_H)
			if not best or score > best then best, cols, rows, cw, ch = score, c, r, w, h end
		end
	end
	local minimized = 0
	if not best then
		cols = math.max(math.floor((uw - m) / (TILE_MIN_W + m)), 1)
		rows = math.max(math.floor((uh - m) / (TILE_MIN_H + m)), 1)
		cw, ch = cells(cols, rows)
		for i = cols * rows + 1, n do
			Layout.Minimize(list[i].id)
			minimized = minimized + 1
		end
	end
	for i = 1, math.min(n, cols * rows) do
		local record = list[i]
		local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
		setRecordRect(record, ux + m + col * (cw + m), uy + m + row * (ch + m), math.min(record.w, cw),
			math.min(record.h, ch))
	end
	return minimized
end

function Layout.Arrange(skip)
	local list = {}
	for _, record in ipairs(doc.windows) do
		if record.state ~= PP.State.MINIMIZED and not record.locked and #record.tabs > 0 and not (skip and skip(record)) then
			list[#list + 1] = record
		end
	end
	if #list == 0 then return "rows", 0 end
	Util.SortByTitle(list)
	for _, record in ipairs(list) do
		if record.state == PP.State.MAXIMIZED then
			local r = record.restore or record
			record.state, record.restore = PP.State.NORMAL, nil
			record.w, record.h = r.w, r.h
			noteChange("state", record.id)
		end
	end
	local ux, uy, uw, uh = Geom.Usable()
	if arrangeInRows(list, ux, uy, uw, uh, ARRANGE_MARGIN) then return "rows", 0 end
	return "grid", arrangeInGrid(list, ux, uy, uw, uh, ARRANGE_MARGIN)
end

-- Maximized windows fill the usable area; everything else is clamped into it.
function Layout.Refit()
	local ux, uy, uw, uh = Geom.Usable()
	for _, record in ipairs(doc.windows) do
		if record.state == PP.State.MAXIMIZED or (record.state == PP.State.MINIMIZED and record.restore) then
			setRecordRect(record, ux, uy, uw, uh)
		else
			setRecordRect(record, Geom.Fit(record.x, record.y, record.w, record.h, ux, uy, uw, uh))
		end
		local r = record.restore
		if r then r.x, r.y, r.w, r.h = Geom.Fit(r.x, r.y, r.w, r.h, ux, uy, uw, uh) end
	end
end

-- Every stored rectangle scales with the resolution, then gets clamped. Crops are
-- content pixels, which don't scale.
function Layout.RescaleAll(oldW, oldH)
	local nw, nh = ScrW(), ScrH()
	doc.screen = { w = nw, h = nh }
	if not (Util.Finite(oldW) and Util.Finite(oldH)) or oldW <= 0 or oldH <= 0 then return end
	if oldW == nw and oldH == nh then return end
	local kx, ky = nw / oldW, nh / oldH
	-- A window against an edge of the screen stays against it: right stays right, bottom stays bottom, and
	-- one that spans the whole width or height still does. Edges are those of the usable area; the old
	-- one is the new one with the same taskbar.
	local ux, uy, uw, uh = Geom.Usable()
	local ox, oy, ow, oh = ux, uy, oldW - (nw - uw), oldH - (nh - uh)
	local near = math.max(2, PP.Settings.Get("snapDistance"))
	local function scale(r)
		local left, top = r.x <= ox + near, r.y <= oy + near
		local right, bottom = r.x + r.w >= ox + ow - near, r.y + r.h >= oy + oh - near
		r.x, r.y = math.Round(r.x * kx), math.Round(r.y * ky)
		r.w, r.h = math.max(MIN_W, math.Round(r.w * kx)), math.max(MIN_H, math.Round(r.h * ky))
		if left and right then
			r.x, r.w = ux, uw
		elseif right then
			r.x = ux + uw - r.w
		elseif left then
			r.x = ux
		end
		if top and bottom then
			r.y, r.h = uy, uh
		elseif bottom then
			r.y = uy + uh - r.h
		elseif top then
			r.y = uy
		end
	end
	for _, record in ipairs(doc.windows) do
		scale(record)
		if record.restore then scale(record.restore) end
		for _, tab in ipairs(record.tabs) do
			if tab.size then
				tab.size.w = math.max(MIN_W, math.Round(tab.size.w * kx))
				tab.size.h = math.max(MIN_H, math.Round(tab.size.h * ky))
			end
		end
		noteChange("geometry", record.id)
	end
	Layout.Refit()
end

hook.Add("OnScreenSizeChanged", "PinnedPanels.Layout", function(oldW, oldH)
	withoutUndo(Layout.RescaleAll, oldW, oldH)
end)

-- The taskbar's settings change the usable area.
local USABLE_SETTINGS = { taskbar = true, taskbarSide = true, taskbarSize = true, taskbarAutoHide = true }
hook.Add("PinnedPanelsSettingChanged", "PinnedPanels.Layout", function(key)
	if USABLE_SETTINGS[key] then withoutUndo(Layout.Refit) end
end)

-- So does the UI scale, which the taskbar is drawn at.
hook.Add("PinnedPanelsScaleChanged", "PinnedPanels.Layout", function() withoutUndo(Layout.Refit) end)
