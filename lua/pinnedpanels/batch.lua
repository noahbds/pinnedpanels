-- PP.Batch: a selection of windows and what can be done to a list of them in one go.

local PP = PinnedPanels
local Layout, Sources, Desktop = PP.Layout, PP.Sources, PP.Desktop

-- ── Several windows at once ─────────────────────────────────
-- A selection (made on the Pinned page or by Ctrl-clicking taskbar entries) and what can be done to a
-- list of windows in one go. Every operation takes the ids it works on, so "all" and "the selection"
-- are the same code; all of one call's changes land in the same frame, which makes them one undo step.

-- A table of its own each load, so nothing an earlier load defined lingers; the selection is kept.
PP.Batch = { selected = PP.Batch and PP.Batch.selected or {} } -- selected: window id -> true, for the session
local Batch = PP.Batch

local MAX_GROUP_TABS = PP.Limits.MAX_TABS
local CONFIRM_ABOVE = 3 -- unpinning more windows than this asks first

local function selectionChanged()
	hook.Run("PinnedPanelsSelectionChanged")
end

function Batch.IsSelected(id)
	return Batch.selected[id] == true
end

function Batch.Toggle(id, on)
	if on == nil then on = not Batch.selected[id] end
	Batch.selected[id] = on and true or nil
	selectionChanged()
end

function Batch.Set(ids)
	Batch.selected = {}
	for _, id in ipairs(ids) do Batch.selected[id] = true end
	selectionChanged()
end

function Batch.Clear()
	if next(Batch.selected) == nil then return end
	Batch.selected = {}
	selectionChanged()
end

-- Window ids, sorted as their windows are by PP.Util.SortByTitle.
local function byTitle(ids)
	local records = {}
	for _, id in ipairs(ids) do records[#records + 1] = Layout.Get(id) end
	PP.Util.SortByTitle(records)
	for i, record in ipairs(records) do ids[i] = record.id end
	return ids
end

-- The selected windows that still exist, by title. Ones that were unpinned since are forgotten.
function Batch.Ids()
	local ids = {}
	for id in pairs(Batch.selected) do
		if Layout.Get(id) then ids[#ids + 1] = id else Batch.selected[id] = nil end
	end
	return byTitle(ids)
end

-- Asked every frame by the Pinned page while it is open: counted, not listed and sorted.
function Batch.Count()
	local n = 0
	for id in pairs(Batch.selected) do
		if Layout.Get(id) then n = n + 1 end
	end
	return n
end

-- Every window, by title.
function Batch.All()
	local ids = {}
	for _, record in ipairs(Layout.Windows()) do ids[#ids + 1] = record.id end
	return byTitle(ids)
end

local function each(ids, fn)
	local n = 0
	for _, id in ipairs(ids) do
		local record = Layout.Get(id)
		if record and fn(id, record) ~= false then n = n + 1 end
	end
	return n
end

function Batch.Minimize(ids)
	return each(ids, function(id, record)
		if record.state == PP.State.MINIMIZED or #record.tabs == 0 then return false end
		Layout.Minimize(id)
	end)
end

-- Back on screen: restored if it was minimized, and shown if it was still held back from joining
-- (the "restore when joining" setting turned off).
function Batch.Restore(ids)
	Desktop.SetHeld(ids, false)
	return each(ids, function(id) Layout.Restore(id) end)
end

function Batch.Lock(ids, on)
	return each(ids, function(id) Layout.SetLocked(id, on) end)
end

function Batch.Opacity(ids, frac)
	return each(ids, function(id) Layout.SetOpacity(id, frac) end)
end

-- Unpins them. More than a few asks first, unless sure is given: this is how a layout gets lost.
function Batch.Unpin(ids, sure)
	local list = {}
	for _, id in ipairs(ids) do
		if Layout.Get(id) then list[#list + 1] = id end
	end
	if #list == 0 then return 0 end
	if #list > CONFIRM_ABOVE and not sure then
		Derma_Query(PP.L("batch.unpin_confirm", #list), PP.L("batch.unpin_title"),
			PP.L("batch.unpin_yes", #list), function() Batch.Unpin(list, true) end,
			PP.L("btn.cancel"), function() end)
		return 0
	end
	for _, id in ipairs(list) do
		Batch.selected[id] = nil
		Layout.Unpin(id)
	end
	selectionChanged()
	return #list
end

local function tabCount(ids)
	local n = 0
	for _, id in ipairs(ids) do
		local record = Layout.Get(id)
		if record then n = n + #record.tabs end
	end
	return n
end

-- Puts the windows' tabs together in tabbed windows: one, or as many as it takes at MAX_GROUP_TABS
-- tabs each. Named title if given (a second one is "title (2)"), else the first window takes the
-- others. Returns the ids of the windows that hold them now.
function Batch.Group(ids, title)
	-- A blank name (an empty dialog) is no name: the first window takes the others.
	if isstring(title) and string.Trim(title) == "" then title = nil end
	local sources = {}
	for _, id in ipairs(ids) do
		local record = Layout.Get(id)
		if record and #record.tabs > 0 then sources[#sources + 1] = id end
	end
	if tabCount(sources) < 2 then return {} end
	local targets, target = {}, nil
	local function room()
		local record = target and Layout.Get(target)
		return record and MAX_GROUP_TABS - #record.tabs or 0
	end
	local function nextTarget(first)
		if title then
			target = Layout.NewGroup(#targets == 0 and title or (title .. " (" .. (#targets + 1) .. ")"))
		else
			target = first
		end
		targets[#targets + 1] = target
	end
	for _, id in ipairs(sources) do
		local record = Layout.Get(id)
		if record then
			if not target or (id ~= target and #record.tabs > room()) then
				-- An untitled group grows from one of the windows themselves.
				nextTarget(id)
			end
			if not target then break end -- a group that couldn't be made: nothing is split
			if id ~= target then Layout.MoveAllTabs(id, target) end
		end
	end
	for _, id in ipairs(sources) do Batch.selected[id] = nil end
	selectionChanged()
	return targets
end

-- The spawn-menu category of a window that holds a single tool, or nil.
local function categoryOf(record)
	if record.title or #record.tabs ~= 1 then return nil end
	local sourceEntry = Sources.catalogue[record.tabs[1].src]
	return sourceEntry and sourceEntry.kind == "tool" and sourceEntry.category or nil
end

-- Tool windows are put together by spawn-menu category, each category in a tabbed window of its
-- name (sixty windows become a handful). A category with one window is left alone. Returns how many
-- windows were merged away and how many groups hold them.
function Batch.GroupByCategory(ids)
	local cats, order = {}, {}
	for _, id in ipairs(ids) do
		local record = Layout.Get(id)
		local cat = record and categoryOf(record)
		if cat then
			if not cats[cat] then
				cats[cat] = {}
				order[#order + 1] = cat
			end
			cats[cat][#cats[cat] + 1] = id
		end
	end
	local merged, groups = 0, 0
	for _, cat in ipairs(order) do
		if #cats[cat] >= 2 then
			local made = Batch.Group(cats[cat], cat)
			merged, groups = merged + #cats[cat], groups + #made
		end
	end
	return merged, groups
end

-- One window's look (colours, accent, idle opacity) given to the others.
function Batch.CopyLook(fromId, ids)
	local from = Layout.Get(fromId)
	if not from then return 0 end
	local function copy(c) return c and Color(c.r, c.g, c.b, c.a) or nil end
	return each(ids, function(id)
		if id == fromId then return false end
		Layout.SetColors(id,
			{ bg = copy(from.colors.bg), header = copy(from.colors.header), text = copy(from.colors.text) })
		Layout.SetAccent(id, copy(from.accent))
		Layout.SetOpacity(id, from.opacity)
	end)
end

-- One window's size given to the others, each where it is. Locked windows keep theirs.
function Batch.CopySize(fromId, ids)
	local from = Layout.Get(fromId)
	if not from then return 0 end
	return each(ids, function(id, record)
		if id == fromId or record.locked then return false end
		Layout.SetGeometry(id, record.x, record.y, from.w, from.h)
	end)
end

-- Pins every tool of a spawn-menu category that isn't pinned yet, together in a tabbed window named
-- after it (several when there are more than MAX_GROUP_TABS). Returns the ids of those windows.
function Batch.PinCategory(category)
	local keys = {}
	for _, sourceEntry in ipairs(Sources.tools) do
		if sourceEntry.category == category
			and not Layout.Find(sourceEntry.key) then
			keys[#keys + 1] = sourceEntry.key
		end
	end
	if #keys == 0 then return {} end
	if #keys == 1 then return { (Layout.Pin(keys[1])) } end
	local made = {}
	for _, key in ipairs(keys) do made[#made + 1] = (Layout.Pin(key)) end
	local groups = Batch.Group(made, category)
	for _, id in ipairs(groups) do Desktop.Unhold(id) end
	return groups
end
