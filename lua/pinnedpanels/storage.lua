-- The layout file: debounced atomic writes with a backup, quarantine of unreadable files,
-- Sanitize for files and imports alike, and export/import strings. The only file.* user.

local PP = PinnedPanels
PP.Storage = PP.Storage or {}
local Storage, Util = PP.Storage, PP.Util

local DIR = "pinnedpanels"
local MAIN = "pinnedpanels/layout.json"
local BAK = "pinnedpanels/layout_bak.json"
local TMP = "pinnedpanels/layout_tmp.json"
local TIMER = "PinnedPanels.Storage"
local DEBOUNCE = 0.5

local VERSION = 2
local PREFIX = "PP2:"
local MAX_IMPORT = 64 * 1024
local MAX_DECOMPRESSED = 256 * 1024
-- Bounds for what a saved or shared layout may hold. Windows: well above what anyone pins by hand (a
-- player with 62 was two away from the old limit of 64, past which windows were dropped on loading).
local MAX_WINDOWS, MAX_TABS = 512, PP.Limits.MAX_TABS
local MAX_TITLE, MAX_SRC = PP.Limits.MAX_TITLE, 128
local MAX_COORD = 32768
local KINDS = { tool = true, creation = true, postprocess = true, adopt = true, active = true, quick = true }
local DFRAME_STRIP = 29 -- DFrame's top dock padding, cropped away when its contents are embedded
local STATES = { normal = true, minimized = true, maximized = true, rolled = true }
-- "manage" is read from layouts saved before it was removed, and becomes "embed". Migration: can go
-- after 2027-06, when no layout saved before 2026-11 should be left.
local ADOPT_MODES = { manage = true, embed = true, part = true }
local MAX_PATH = 16
local CONTROL_KINDS = { slider = true, check = true, combo = true }
local MAX_CONTROLS, MAX_CHOICES = PP.Limits.MAX_CONTROLS, PP.Limits.MAX_CHOICES
local KEEP_QUARANTINED = 5 -- damaged layout files kept aside, newest first
local RETRY_DELAY = 5      -- seconds before a write that failed is tried again
local MAX_VALUE = 1e9

Storage.VERSION = VERSION
Storage.readOnly = false
local dirty = false

local function notify(key, ...)
	local text = PP.L(key, ...)
	PP.Notify("error", text)
	MsgC(PP.Theme.consoleWarn, "[Pinned Panels] ", color_white, text, "\n")
end

-- ── Sanitize ────────────────────────────────────────────────

local function int(v, lo, hi)
	v = tonumber(v)
	if not Util.Finite(v) then return nil end
	return math.Clamp(math.Round(v), lo, hi)
end

-- Truncating by bytes can split a UTF-8 character; drop the broken tail.
local function text(v, max)
	if not isstring(v) or v == "" then return nil end
	return Util.Truncate(v, max)
end

local function rectFields(t, minSize)
	if not istable(t) then return nil end
	local w, h = int(t.w, minSize, MAX_COORD), int(t.h, minSize, MAX_COORD)
	if not (w and h) then return nil end
	return int(t.x, -MAX_COORD, MAX_COORD), int(t.y, -MAX_COORD, MAX_COORD), w, h
end

-- An adopted panel's record. A recipe that can't be used safely becomes "watch"; "session" is
-- never saved, so it never loads.
local function sanitizeRecipe(rawRecipe)
	local kind = istable(rawRecipe) and rawRecipe.kind
	if kind == "class" then
		local class = text(rawRecipe.class, MAX_TITLE)
		if class then return { kind = "class", class = class } end
	elseif kind == "desktop" then
		local id = text(rawRecipe.id, MAX_TITLE)
		if id then return { kind = "desktop", id = id } end
	elseif kind == "command" then
		local command = text(rawRecipe.command, MAX_TITLE)
		if command and command:match("^[%w_%.%-+]+$") then
			local args = text(rawRecipe.args, MAX_SRC)
			if args and args:find("[%c]") then args = nil end
			return { kind = "command", command = command, args = args, confirmed = rawRecipe.confirmed == true }
		end
	end
	return { kind = "watch" }
end

local function sanitizeAdopt(rawAdopt)
	if not istable(rawAdopt) or not ADOPT_MODES[rawAdopt.mode] or not istable(rawAdopt.signature) then return nil end
	local rawSignature = rawAdopt.signature
	local sig = {
		src = text(rawSignature.src, MAX_SRC),
		src2 = text(rawSignature.src2, MAX_SRC),
		addon = text(rawSignature.addon, MAX_TITLE),
		class = text(rawSignature.class, MAX_TITLE),
		base = text(rawSignature.base, MAX_TITLE),
		title = text(rawSignature.title, MAX_TITLE),
		w = int(rawSignature.w, 0, MAX_COORD),
		h = int(rawSignature.h, 0, MAX_COORD),
		hud = rawSignature.hud == true,
		popup = rawSignature.popup == true,
		desktop = text(rawSignature.desktop, MAX_TITLE),
	}
	if not (sig.w and sig.h) then sig.w, sig.h = nil, nil end
	if rawAdopt.mode == "part" then
		if not istable(rawSignature.path) or #rawSignature.path == 0
			or #rawSignature.path > MAX_PATH then
			return nil
		end
		sig.path = {}
		for i, step in ipairs(rawSignature.path) do
			local index = istable(step) and int(step.i, 1, 4096)
			if not index then return nil end
			sig.path[i] = { i = index, n = int(step.n, 1, 4096) or nil, class = text(step.class, MAX_TITLE) }
		end
	end
	local recipe = sanitizeRecipe(rawAdopt.recipe)
	-- Reopening at join is on unless turned off; autoFails counts joins it didn't come back on.
	local autoOpen
	if rawAdopt.autoOpen == false then autoOpen = false end
	return {
		mode = rawAdopt.mode == "manage" and "embed" or rawAdopt.mode,
		signature = sig,
		recipe = recipe,
		needsKeyboard = rawAdopt.needsKeyboard == true,
		autoOpen = autoOpen,
		autoFails = int(rawAdopt.autoFails, 1, 9)
	}
end

local function number(v)
	v = tonumber(v)
	if not Util.Finite(v) then return nil end
	return math.Clamp(v, -MAX_VALUE, MAX_VALUE)
end

-- A quick control. Its convar must look like a convar name; whether it exists is checked when built.
local function sanitizeControl(rawControl)
	if not istable(rawControl) or not CONTROL_KINDS[rawControl.kind] then return nil end
	local convar = text(rawControl.convar, MAX_TITLE)
	if not convar or not convar:match("^[%w_%.%-]+$") then return nil end
	local control = { kind = rawControl.kind, convar = convar, label = text(rawControl.label, MAX_TITLE) or convar }
	if rawControl.kind == "slider" then
		control.min, control.max, control.decimals = number(rawControl.min), number(rawControl.max),
			int(rawControl.decimals, 0, 6) or 0
		if not (control.min and control.max) then return nil end
	elseif rawControl.kind == "combo" then
		control.choices = {}
		for i, choice in ipairs(istable(rawControl.choices) and rawControl.choices or {}) do
			if i > MAX_CHOICES then break end
			local label = istable(choice) and text(choice.text, MAX_TITLE)
			if label then
				control.choices[#control.choices + 1] = {
					text = label,
					data = text(choice.data, MAX_SRC)
				}
			end
		end
	end
	return control
end

local function sanitizeControls(list)
	local controls = {}
	for _, rawControl in ipairs(istable(list) and list or {}) do
		if #controls >= MAX_CONTROLS then break end
		controls[#controls + 1] = sanitizeControl(rawControl)
	end
	return #controls > 0 and controls or nil
end

-- Migration (can go after 2027-06): C-menu widgets used to be built in our own tab ("desktop:<id>");
-- now they are opened as the C menu does and embedded, so an old tab becomes an embedded one that
-- opens its widget again.
local function fromDesktop(t, id)
	return {
		src = "adopt:desktop." .. id,
		title = t.title,
		size = t.size,
		crop = istable(t.crop) and t.crop or { l = 0, t = DFRAME_STRIP, r = 0, b = 0 },
		adopt = { mode = "embed", signature = { desktop = id }, recipe = { kind = "desktop", id = id } },
	}
end

-- The Seen list keeps the same records in its own file (seen.lua), checked the same way.
Storage.SanitizeAdopt, Storage.SanitizeControls, Storage.Int, Storage.Text = sanitizeAdopt, sanitizeControls, int, text

local function sanitizeTab(rawTab, seen, summary)
	if not istable(rawTab) then return nil end
	local widget = isstring(rawTab.src) and PP.Src.NameOf(rawTab.src, "desktop")
	if widget then rawTab = fromDesktop(rawTab, widget) end
	local src = text(rawTab.src, MAX_SRC)
	local kind = src and src:match("^(%a+):.")
	local adopt = kind == "adopt" and sanitizeAdopt(rawTab.adopt)
	local controls = kind == "quick" and sanitizeControls(rawTab.controls)
	if not kind or not KINDS[kind] or seen[src] or (kind == "adopt" and not adopt)
		or (kind == "quick" and not controls) then
		summary.dropped = summary.dropped + 1
		return nil
	end
	seen[src] = true
	local tab = { src = src, title = text(rawTab.title, MAX_TITLE), adopt = adopt or nil, controls = controls or nil }
	if istable(rawTab.size) then
		local w, h = int(rawTab.size.w, 20, MAX_COORD), int(rawTab.size.h, 20, MAX_COORD)
		if w and h then tab.size = { w = w, h = h } end
	end
	if istable(rawTab.crop) then
		local crop = rawTab.crop
		local l, top, r, b = int(crop.l, 0, MAX_COORD), int(crop.t, 0, MAX_COORD), int(crop.r, 0, MAX_COORD),
			int(crop.b, 0, MAX_COORD)
		if l and top and r and b and l + top + r + b > 0 then tab.crop = { l = l, t = top, r = r, b = b } end
	end
	return tab
end

local function sanitizeWindow(rawWindow, seen, summary)
	if not istable(rawWindow) then return nil end
	local tabs = {}
	local savedActive, active = int(rawWindow.active, 1, MAX_TABS) or 1, nil
	if istable(rawWindow.tabs) then
		for i, rawTab in ipairs(rawWindow.tabs) do
			if i > MAX_TABS then
				summary.dropped = summary.dropped + 1
			else
				tabs[#tabs + 1] = sanitizeTab(rawTab, seen, summary)
				-- The saved active tab, counted among the tabs that were kept.
				if i <= savedActive then active = #tabs end
			end
		end
	end
	local title = text(rawWindow.title, MAX_TITLE)
	-- A window without tabs is only kept as a named group.
	if #tabs == 0 and not title then return nil end

	local x, y, width, height = rectFields(rawWindow, 20)
	local record = {
		id = isstring(rawWindow.id) and rawWindow.id:match("^w%d+$") and rawWindow.id or nil,
		tabs = tabs,
		active = math.Clamp(active or 1, 1, math.max(#tabs, 1)),
		x = x or 120,
		y = y or 120,
		w = width or PP.Limits.DEFAULT_W,
		h = height or PP.Limits.DEFAULT_H,
		state = STATES[rawWindow.state] and rawWindow.state or PP.State.NORMAL,
		title = title,
		accent = Util.ArrayToColor(rawWindow.accent),
		locked = rawWindow.locked == true,
		filterBar = rawWindow.filterBar == true,
		fitHeight = rawWindow.fitHeight == true,
		quickKey = int(rawWindow.quickKey, 1, 511),
		showWith = PP.Layout.ShowWithString(PP.Layout.ParseShowWith(rawWindow.showWith)),
		colors = {},
	}
	local opacity = tonumber(rawWindow.opacity)
	if Util.Finite(opacity) then record.opacity = math.Clamp(opacity, 0, 1) end
	if istable(rawWindow.colors) then
		record.colors.bg = Util.ArrayToColor(rawWindow.colors.bg)
		record.colors.header = Util.ArrayToColor(rawWindow.colors.header)
		record.colors.text = Util.ArrayToColor(rawWindow.colors.text)
	end
	-- Minimized from maximized, it keeps the rect it goes back to as well (Layout.Restore).
	if record.state == PP.State.MAXIMIZED or record.state == PP.State.MINIMIZED then
		local rx, ry, rw, rh = rectFields(rawWindow.restore, 20)
		if rx and ry then record.restore = { x = rx, y = ry, w = rw, h = rh } end
	end
	return record
end

-- Returns a clean document and { windows, tabs, dropped }. Never fails: junk becomes an empty document.
function Storage.Sanitize(raw)
	local summary = { windows = 0, tabs = 0, dropped = 0 }
	local doc = { v = VERSION, windows = {}, nextId = 1 }
	if not istable(raw) then return doc, summary end

	if istable(raw.screen) then
		local w, h = int(raw.screen.w, 320, MAX_COORD), int(raw.screen.h, 200, MAX_COORD)
		if w and h then doc.screen = { w = w, h = h } end
	end

	local seenSrc, seenId, maxId = {}, {}, 0
	if istable(raw.windows) then
		for _, rawWindow in ipairs(raw.windows) do
			if #doc.windows >= MAX_WINDOWS then
				summary.dropped = summary.dropped + 1
			else
				local record = sanitizeWindow(rawWindow, seenSrc, summary)
				if record then
					if record.id and not seenId[record.id] then
						seenId[record.id] = true
						maxId = math.max(maxId, tonumber(record.id:sub(2)))
					else
						record.id = nil
					end
					doc.windows[#doc.windows + 1] = record
					summary.windows = summary.windows + 1
					summary.tabs = summary.tabs + #record.tabs
				else
					summary.dropped = summary.dropped + 1
				end
			end
		end
	end

	-- Ids are only trusted when unique; everything else gets a fresh one.
	for _, record in ipairs(doc.windows) do
		if not record.id then
			maxId = maxId + 1
			record.id = "w" .. maxId
		end
	end
	doc.nextId = math.max(maxId + 1, int(raw.nextId, 1, 1e9) or 1)
	return doc, summary
end

-- ── Encode ──────────────────────────────────────────────────

local function colorOrNil(c) return c and Util.ColorToArray(c) or nil end

-- A JSON-safe copy of the document: colours become arrays, and adopted panels pinned for this session only
-- are left out; nothing else changes.
function Storage.Encode(doc)
	local encoded = { v = VERSION, screen = doc.screen, nextId = doc.nextId, windows = {} }
	for _, record in ipairs(doc.windows) do
		local tabs = {}
		for _, tab in ipairs(record.tabs) do
			if not (tab.adopt and tab.adopt.recipe.kind == "session") then
				tabs[#tabs + 1] = {
					src = tab.src,
					title = tab.title,
					size = tab.size,
					crop = tab.crop,
					adopt = tab.adopt,
					controls = tab.controls
				}
			end
		end
		if #tabs > 0 or record.title then
			encoded.windows[#encoded.windows + 1] = {
				id = record.id,
				tabs = tabs,
				active = math.min(record.active, math.max(#tabs, 1)),
				x = record.x,
				y = record.y,
				w = record.w,
				h = record.h,
				state = record.state,
				restore = record.restore,
				title = record.title,
				accent = colorOrNil(record.accent),
				locked = record.locked,
				filterBar = record.filterBar,
				fitHeight = record.fitHeight or nil,
				opacity = record.opacity,
				quickKey = record.quickKey,
				showWith = record.showWith,
				colors = {
					bg = colorOrNil(record.colors.bg),
					header = colorOrNil(record.colors.header),
					text = colorOrNil(record.colors.text)
				},
			}
		end
	end
	return encoded
end

-- ── Files ───────────────────────────────────────────────────

local function readDoc(path)
	if not file.Exists(path, "DATA") then return nil, "missing" end
	local raw = util.JSONToTable(file.Read(path, "DATA") or "", true)
	if not istable(raw) or not istable(raw.windows) then return nil, "corrupt" end
	if (tonumber(raw.v) or 0) > VERSION then
		Storage.readOnly = true
		notify("storage.newer")
	end
	local doc, summary = Storage.Sanitize(raw)
	if summary.dropped > 0 then notify("storage.dropped", summary.dropped) end
	return doc
end

-- Moves an unreadable layout aside so nothing ever overwrites it. If that fails, stop writing.
local function quarantine(path)
	local target = "pinnedpanels/layout_corrupt_" .. os.time() .. ".json"
	if not file.Rename(path, target) then
		Storage.readOnly = true
		return nil
	end
	-- Only the newest few are kept: the names carry the time, so they sort oldest first.
	local old = file.Find("pinnedpanels/layout_corrupt_*.json", "DATA", "nameasc")
	for i = 1, #old - KEEP_QUARANTINED do file.Delete("pinnedpanels/" .. old[i]) end
	return target
end

-- The saved document, or nil for a fresh start. Falls back to the backup when the main file is
-- damaged, or missing because a write was interrupted between its two renames.
function Storage.Load()
	Storage.readOnly = false
	local doc, err = readDoc(MAIN)
	if doc then return doc end
	if err == "missing" then return (readDoc(BAK)) end

	local moved = quarantine(MAIN)
	local bak = readDoc(BAK)
	if not moved then
		notify("storage.stuck")
	elseif bak then
		notify("storage.recovered", moved)
	else
		notify("storage.quarantined", moved)
	end
	return bak
end

-- Write the temp file, keep the current file as the backup, then rename the temp file into place.
function Storage.Flush()
	timer.Remove(TIMER)
	if not dirty or Storage.readOnly then return end

	local json = util.TableToJSON(Storage.Encode(PP.Layout.Document()), true)
	file.CreateDir(DIR)
	file.Write(TMP, json)
	if file.Size(TMP, "DATA") ~= #json then
		-- Still dirty: tried again a little later, and on the next change.
		notify("storage.write_failed")
		timer.Create(TIMER, RETRY_DELAY, 1, Storage.Flush)
		return
	end
	dirty = false
	if file.Exists(MAIN, "DATA") then
		file.Delete(BAK)
		-- A rename that fails leaves the main file where it is: it is copied to the backup instead,
		-- so the write below never replaces the only copy.
		if not file.Rename(MAIN, BAK) then file.Write(BAK, file.Read(MAIN, "DATA") or "") end
	end
	if not file.Rename(TMP, MAIN) then
		file.Write(MAIN, json)
		file.Delete(TMP)
	end
end

-- Coalesces writes: the file is written once changes stop for DEBOUNCE seconds.
function Storage.MarkDirty()
	dirty = true
	timer.Create(TIMER, DEBOUNCE, 1, Storage.Flush)
end

hook.Add("ShutDown", "PinnedPanels.Storage", Storage.Flush)

-- ── Export / import ─────────────────────────────────────────

function Storage.Export(doc)
	return PREFIX .. util.Base64Encode(util.Compress(util.TableToJSON(Storage.Encode(doc))), true)
end

-- Parses a shared string without touching anything. Returns doc, summary or nil, reason key.
function Storage.Import(s)
	if not isstring(s) then return nil, "import.empty" end
	s = string.Trim(s)
	if s == "" then return nil, "import.empty" end
	if #s > MAX_IMPORT then return nil, "import.too_big" end
	if s:sub(1, #PREFIX) ~= PREFIX then return nil, "import.not_v2" end

	local packed = util.Base64Decode(s:sub(#PREFIX + 1))
	if not packed or packed == "" then return nil, "import.decode" end
	local json = util.Decompress(packed, MAX_DECOMPRESSED)
	if not json or json == "" then return nil, "import.corrupt" end
	local raw = util.JSONToTable(json)
	if not istable(raw) or not istable(raw.windows) then return nil, "import.invalid" end

	local doc, summary = Storage.Sanitize(raw)
	if #doc.windows == 0 then return nil, "import.invalid" end
	-- A shared layout never runs a command by itself: its commands are listed for the player, who
	-- allows them all or none where the layout is imported (Storage.AllowCommands). Nor does it
	-- choose a panel class to create: those wait for their addon to open them.
	local commands, listed = {}, {}
	for _, record in ipairs(doc.windows) do
		for _, tab in ipairs(record.tabs) do
			local r = tab.adopt and tab.adopt.recipe
			if r and r.kind == "command" then
				r.confirmed = false
				local line = r.args and r.command .. " " .. r.args or r.command
				if not listed[line] then
					listed[line] = true
					commands[#commands + 1] = line
				end
			elseif r and r.kind == "class" then
				tab.adopt.recipe = { kind = "watch" }
			end
		end
	end
	summary.commands = commands
	return doc, summary
end

-- An imported layout's commands, allowed or not, all at once: allowed, each pin opens with its command;
-- not allowed, each waits for its addon to show its window.
function Storage.AllowCommands(doc, allow)
	for _, record in ipairs(doc.windows) do
		for _, tab in ipairs(record.tabs) do
			local r = tab.adopt and tab.adopt.recipe
			if r and r.kind == "command" and not r.confirmed then
				if allow then r.confirmed = true else tab.adopt.recipe = { kind = "watch" } end
			end
		end
	end
end
