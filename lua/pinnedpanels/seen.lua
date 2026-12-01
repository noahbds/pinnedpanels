-- Seen: everything the player ever pinned, of any kind (a tool, a content page, a widget, another
-- addon's window or a part of one, a set of quick controls), kept after it is unpinned so it can be
-- pinned again as it was: its size and place, its crop, its name, and for another addon's window how it
-- is recognized and how it comes back. The hub's Seen page lists it. Kept in its own file, apart from the
-- layout: importing or resetting a layout doesn't forget what was seen.

local PP = PinnedPanels
PP.Seen = PP.Seen or {}
local Seen = PP.Seen
local Layout, Storage = PP.Layout, PP.Storage

local DIR, FILE, TMP = "pinnedpanels", "pinnedpanels/seen.json", "pinnedpanels/seen_tmp.json"
local MAX_ENTRIES = 300
local SAVE_TIMER, SAVE_DELAY = "PinnedPanels.Seen", 2
local KINDS = { tool = true, creation = true, postprocess = true, active = true, quick = true, adopt = true }

Seen.entries = Seen.entries or {} -- key -> entry
Seen.current = Seen.current or {} -- key -> the id of the window that has it now
local dirty = false

-- What a tab is, whatever window or layout it is in. A tool is its source; another addon's panel is what
-- it is recognized by (its "adopt:<n>" is only a number in one layout); quick controls are their convars.
local function keyOf(tab)
	local kind = PP.Src.Kind(tab.src)
	if kind == "adopt" then
		local s = tab.adopt.signature
		local path = {}
		for i, step in ipairs(s.path or {}) do path[i] = (step.class or "?") .. "#" .. (step.n or step.i or 0) end
		return table.concat({ "adopt", tab.adopt.mode, s.desktop or "", s.src or "", s.class or "", s.title or "",
			table.concat(path, "/") }, "|")
	elseif kind == "quick" then
		local vars = {}
		for i, c in ipairs(tab.controls or {}) do vars[i] = tostring(c.convar) end
		table.sort(vars)
		return "quick|" .. table.concat(vars, ",")
	end
	return tab.src
end

local function entryOf(key, record, tab)
	local kind = PP.Src.Kind(tab.src)
	return {
		key = key,
		kind = kind,
		src = kind ~= "adopt" and kind ~= "quick" and tab.src or nil,
		title = Layout.TabTitle(tab),
		custom = tab.title,
		addon = tab.adopt and tab.adopt.signature.addon or nil,
		x = record.x,
		y = record.y,
		w = record.w,
		h = record.h,
		crop = tab.crop and table.Copy(tab.crop) or nil,
		adopt = tab.adopt and table.Copy(tab.adopt) or nil,
		controls = tab.controls and table.Copy(tab.controls) or nil,
	}
end

local function save()
	local list = Seen.List()
	while #list > MAX_ENTRIES do table.remove(list) end
	local json = util.TableToJSON({ version = 1, entries = list }, true)
	-- The same list written again (a window unpinned and pinned back) would only change the order of
	-- its keys: the file is left as it is.
	local old = file.Read(FILE, "DATA")
	if old and PP.Util.SameData(util.JSONToTable(old), util.JSONToTable(json)) then
		dirty = false
		return
	end
	file.CreateDir(DIR)
	-- Through a temp file, so a write cut short never leaves a half file in place of the list.
	file.Write(TMP, json)
	if file.Size(TMP, "DATA") ~= #json then return end
	file.Delete(FILE)
	if not file.Rename(TMP, FILE) then
		file.Write(FILE, json)
		file.Delete(TMP)
	end
	dirty = false
end

local function markDirty()
	dirty = true
	timer.Create(SAVE_TIMER, SAVE_DELAY, 1, save)
end

-- Writes a change now instead of SAVE_DELAY later.
function Seen.Flush()
	if not dirty then return end
	timer.Remove(SAVE_TIMER)
	save()
end

local SAME = { "title", "custom", "x", "y", "w", "h" }

-- Whether a tab's content (its adopt record, crop or controls) may have changed since the last look.
-- Moving and resizing, by far the most frequent changes, don't change it, and then an entry that is
-- kept up to date only has its place and name looked at, not its records copied again.
local contentStale = true
hook.Add("PinnedPanelsChanged", "PinnedPanels.SeenContent", function(kind)
	if kind ~= "geometry" and kind ~= "state" then contentStale = true end
end)

-- Brings the entry for one pinned tab up to date. Returns whether the list itself changed (an entry
-- was added, or pinned once more).
local function updateSeenEntry(key, record, tab)
	local old = Seen.entries[key]
	local pinnedAgain = old and Seen.scanned and not Seen.current[key]

	if old and not pinnedAgain and not contentStale then
		-- Only the place and the name can have changed: updated where they are.
		local title, custom = Layout.TabTitle(tab), tab.title
		if old.title ~= title or old.custom ~= custom or old.x ~= record.x or old.y ~= record.y
			or old.w ~= record.w or old.h ~= record.h then
			old.title, old.custom, old.x, old.y, old.w, old.h = title, custom, record.x, record.y, record.w, record.h
			markDirty()
		end
		return false
	end

	if not old and Seen.scanned and Seen.current[key] then
		-- Forgotten while it was pinned: it stays off the list until it is pinned again.
		return false
	end

	local seenEntry = entryOf(key, record, tab)
	Seen.entries[key] = seenEntry
	if not old then
		seenEntry.first, seenEntry.last, seenEntry.count = os.time(), os.time(), 1
		markDirty()
		return true
	end
	seenEntry.first, seenEntry.last, seenEntry.count = old.first, old.last, old.count
	-- Not on the first look of a session: what was already pinned at join wasn't pinned again.
	if pinnedAgain then
		seenEntry.last, seenEntry.count = os.time(), (old.count or 1) + 1
		markDirty()
		return true
	end
	for _, field in ipairs(SAME) do
		if seenEntry[field] ~= old[field] then
			markDirty()
			break
		end
	end
	return false
end

-- Looks at what is pinned now. Something that wasn't pinned a moment ago is new, or pinned once more;
-- something still pinned keeps its entry up to date, so what is remembered is how it was last.
function Seen.Scan()
	local now, listChanged = {}, false
	for _, record in ipairs(Layout.Windows()) do
		for _, tab in ipairs(record.tabs) do
			local key = keyOf(tab)
			now[key] = record.id
			if updateSeenEntry(key, record, tab) then listChanged = true end
		end
	end
	Seen.current, Seen.scanned, contentStale = now, true, false
	if listChanged then hook.Run("PinnedPanelsSeenChanged") end
end

-- Most recently pinned first.
function Seen.List()
	local list = {}
	for _, seenEntry in pairs(Seen.entries) do list[#list + 1] = seenEntry end
	table.sort(list, function(a, b)
		if a.last ~= b.last then return (a.last or 0) > (b.last or 0) end
		return a.key < b.key
	end)
	return list
end

-- The id of the window that has an entry now, or nil.
function Seen.PinnedAt(seenEntry)
	local id = Seen.current[seenEntry.key]
	return id and Layout.Get(id) and id or nil
end

-- Whether it can be pinned now: a tool or a page whose addon isn't loaded can't.
function Seen.Available(seenEntry)
	if seenEntry.kind == "adopt" or seenEntry.kind == "quick" then return true end
	return PP.Sources.Get(seenEntry.src) ~= nil
end

-- Pins an entry again as it was, or brings its window up if it is pinned. Another addon's window is
-- pinned waiting: taken at once if it is open, opened if we know how, else when its addon opens it.
-- Returns the window id.
function Seen.Pin(seenEntry)
	local at = Seen.PinnedAt(seenEntry)
	if at then
		PP.Desktop.RestoreAndFront(at)
		return at
	end
	if seenEntry.kind == "adopt" then
		local id = Layout.PinAdopted(table.Copy(seenEntry.adopt), seenEntry.x or 200, seenEntry.y or 200, seenEntry.w
			or 400, seenEntry.h or 300)
		if seenEntry.crop then Layout.SetCrop(id, 1, table.Copy(seenEntry.crop)) end
		if seenEntry.custom then Layout.Rename(id, 1, seenEntry.custom) end
		PP.Desktop.Unhold(id)
		PP.Recipes.StartCatching()
		local record = Layout.Get(id)
		local tab = record and record.tabs[1]
		if tab and PP.Recipes.CanOpen(tab.adopt) then PP.Recipes.Open(record, tab) end
		PP.Desktop.Front(id)
		return id
	elseif seenEntry.kind == "quick" then
		local id
		for _, c in ipairs(seenEntry.controls or {}) do
			id = Layout.AddControl(id, id and 1 or nil, table.Copy(c)) or id
		end
		if id then
			Layout.SetGeometry(id, seenEntry.x or 200, seenEntry.y or 200, seenEntry.w or 280, seenEntry.h or 200)
			PP.Desktop.Unhold(id)
			PP.Desktop.Front(id)
		end
		return id
	end
	if not Seen.Available(seenEntry) then
		PP.Notify("hint", PP.L("seen.unavailable"))
		return nil
	end
	local id = PP.Desktop.PinSource(seenEntry.src)
	if id and seenEntry.w
		and seenEntry.h then
		Layout.SetGeometry(id, seenEntry.x or 200, seenEntry.y or 200, seenEntry.w,
			seenEntry.h)
	end
	return id
end

-- Takes an entry off the list. Something pinned now comes back on it the next time it is pinned, or
-- at the next join if it is still pinned then.
function Seen.Forget(key)
	if not Seen.entries[key] then return end
	Seen.entries[key] = nil
	markDirty()
	hook.Run("PinnedPanelsSeenChanged")
end

function Seen.Clear()
	Seen.entries = {}
	markDirty()
	hook.Run("PinnedPanelsSeenChanged")
end

-- ── The file ────────────────────────────────────────────────

local text, int = Storage.Text, Storage.Int

-- One entry read from the file, checked like a layout's tab is (another addon's panel and quick controls
-- go through the layout's own checks), or nil.
local function read(raw)
	if not istable(raw) then return nil end
	local key, kind = text(raw.key, 2048), raw.kind
	if not key or not KINDS[kind] then return nil end
	local seenEntry = {
		key = key,
		kind = kind,
		title = text(raw.title, 128) or "?",
		custom = text(raw.custom, 128),
		addon = text(raw.addon, 128),
		x = int(raw.x, -16384, 16384),
		y = int(raw.y, -16384, 16384),
		w = int(raw.w, 20, 16384),
		h = int(raw.h, 20, 16384),
		first = int(raw.first, 0, 2 ^ 40),
		last = int(raw.last, 0, 2 ^ 40) or 0,
		count = int(raw.count, 1, 2 ^ 30) or 1,
	}
	if istable(raw.crop) then
		local c = raw.crop
		local l, t, r, b = int(c.l, 0, 16384), int(c.t, 0, 16384), int(c.r, 0, 16384), int(c.b, 0, 16384)
		if l and t and r and b and l + t + r + b > 0 then seenEntry.crop = { l = l, t = t, r = r, b = b } end
	end
	if kind == "adopt" then
		seenEntry.adopt = Storage.SanitizeAdopt(raw.adopt)
		if not seenEntry.adopt then return nil end
	elseif kind == "quick" then
		seenEntry.controls = Storage.SanitizeControls(raw.controls)
		if not seenEntry.controls then return nil end
	else
		seenEntry.src = text(raw.src, 512)
		if not seenEntry.src or PP.Src.Kind(seenEntry.src) ~= kind then return nil end
	end
	return seenEntry
end

function Seen.Load()
	local raw = util.JSONToTable(file.Read(FILE, "DATA") or "", true)
	local entries = {}
	for _, r in ipairs(istable(raw) and istable(raw.entries) and raw.entries or {}) do
		local seenEntry = read(r)
		if seenEntry then entries[seenEntry.key] = seenEntry end
	end
	Seen.entries = entries
end

-- Once, not again on a reload of this file: the list in memory is the newer one then.
if not Seen.loaded then
	Seen.loaded = true
	Seen.Load()
end

-- After every frame's changes to the layout, and once the first layout is there.
hook.Add("PinnedPanelsFlushed", "PinnedPanels.Seen", Seen.Scan)
hook.Add("PinnedPanelsCatalogChanged", "PinnedPanels.Seen", Seen.Scan)
hook.Add("ShutDown", "PinnedPanels.Seen", function()
	if dirty then save() end
end)
