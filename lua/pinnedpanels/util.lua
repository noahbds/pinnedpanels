-- Shared helpers: screen geometry (Geom), the colour codec, L() for translations, and Util.NextFrame,
-- the addon's only timer.Simple. Everything here except NextFrame and L is pure.

PinnedPanels = PinnedPanels or {}
local PP = PinnedPanels
PP.Util = PP.Util or {}
PP.Geom = PP.Geom or {}
local Util, Geom = PP.Util, PP.Geom

-- ── Geometry ────────────────────────────────────────────────
-- Rects are tables with x, y, w, h (window records qualify); the area is passed as ux, uy, uw, uh.

-- How thick the taskbar is on screen: its setting is in design pixels, drawn at the UI scale.
function Util.TaskbarThickness()
	local size = PP.Settings.Get("taskbarSize")
	return PP.Theme and PP.Theme.S and PP.Theme.S(size) or size
end

-- The screen area windows may use: the screen minus the taskbar, unless it auto-hides.
function Geom.Usable()
	local x, y, w, h = 0, 0, ScrW(), ScrH()
	local Settings = PP.Settings
	if Settings.Get("taskbar") and not Settings.Get("taskbarAutoHide") then
		local size, side = Util.TaskbarThickness(), Settings.Get("taskbarSide")
		if side == "top" then
			y, h = size, h - size
		elseif side == "left" then
			x, w = size, w - size
		elseif side == "right" then
			w = w - size
		else
			h = h - size
		end
	end
	return x, y, w, h
end

-- Shrinks a rect to fit the area, then moves it inside.
function Geom.Fit(x, y, w, h, ux, uy, uw, uh)
	w, h = math.min(w, uw), math.min(h, uh)
	return math.Clamp(x, ux, ux + uw - w), math.Clamp(y, uy, uy + uh - h), w, h
end

-- Where a new w×h window goes: the preferred spot if nothing is there, else the spot that covers
-- the least of the other windows, scanning rows top-left first. A minimized window's place counts
-- too, for less: it is where that window comes back. Landing on another window's corner costs as much
-- as covering it whole, so when there is no room left windows still step off each other and every
-- title bar can be reached. (Records qualify as rects, which is how a minimized one is told.)
local FREE_STEP, FREE_PAD = 28, 20
local AWAY_WEIGHT, SAME_CORNER, CROWDED = 0.3, 24, 30

function Geom.FreeSpot(w, h, rects, px, py, ux, uy, uw, uh)
	local maxX, maxY = math.max(ux, ux + uw - w), math.max(uy, uy + uh - h)
	-- The rects once, padded, as plain numbers: the scan below asks about a few thousand spots, and
	-- with sixty windows open that is a few hundred thousand comparisons.
	local n, x1, y1, x2, y2, weight, cx, cy = #rects, {}, {}, {}, {}, {}, {}, {}
	for i, r in ipairs(rects) do
		x1[i], y1[i], x2[i], y2[i] = r.x - FREE_PAD, r.y - FREE_PAD, r.x + r.w + FREE_PAD, r.y + r.h + FREE_PAD
		weight[i], cx[i], cy[i] = r.state == PP.State.MINIMIZED and AWAY_WEIGHT or 1, r.x, r.y
	end
	local whole = w * h
	-- What a window at x, y would cover, given up as soon as it passes limit.
	local function cost(x, y, limit)
		local c, xr, yb = 0, x + w, y + h
		for i = 1, n do
			if x < x2[i] and xr > x1[i] and y < y2[i] and yb > y1[i] then
				local ox = (xr < x2[i] and xr or x2[i]) - (x > x1[i] and x or x1[i])
				local oy = (yb < y2[i] and yb or y2[i]) - (y > y1[i] and y or y1[i])
				c = c + ox * oy * weight[i]
				local dx, dy = x - cx[i], y - cy[i]
				if dx < SAME_CORNER and dx > -SAME_CORNER and dy < SAME_CORNER
					and dy > -SAME_CORNER then
					c = c + whole
				end
				if c >= limit then return c end
			end
		end
		return c
	end
	local bx, by = math.Clamp(px, ux, maxX), math.Clamp(py, uy, maxY)
	local best = cost(bx, by, math.huge)
	if best == 0 then return bx, by end
	-- A crowded desktop is searched in wider steps: no spot is free there, and which of two covered
	-- ones is taken matters less than not making the player wait for it.
	local step = n > CROWDED and FREE_STEP * 2 or FREE_STEP
	for y = uy, maxY, step do
		for x = ux, maxX, step do
			local c = cost(x, y, best)
			if c < best then
				best, bx, by = c, x, y
				if c == 0 then return x, y end
			end
		end
	end
	return bx, by
end

-- Snaps one axis of a rect: pos/size on axis "x" or "y", against the area's edges and centre and the
-- other rects' edges (flush and adjacent). A resized edge snaps with size 0. Returns pos unchanged
-- when nothing is within dist.
local SIZE = { x = "w", y = "h" }

function Geom.SnapAxis(pos, size, lo, span, rects, axis, dist)
	local best, bestD = pos, dist + 1
	local function try(line)
		local d = math.abs(pos - line)
		if d < bestD then best, bestD = line, d end
	end
	try(lo)
	try(lo + span - size)
	try(lo + math.floor((span - size) / 2))
	local sizeKey = SIZE[axis]
	for _, r in ipairs(rects) do
		local a, s = r[axis], r[sizeKey]
		try(a)
		try(a + s - size)
		try(a + s)
		try(a - size)
	end
	return bestD <= dist and best or pos
end

function Geom.SnapMove(x, y, w, h, rects, dist, ux, uy, uw, uh)
	return Geom.SnapAxis(x, w, ux, uw, rects, "x", dist), Geom.SnapAxis(y, h, uy, uh, rects, "y", dist)
end

-- A move held to one axis (Shift): the one it has gone furthest along from where it started.
function Geom.KeepAxis(x, y, startX, startY)
	if math.abs(x - startX) >= math.abs(y - startY) then return x, startY end
	return startX, y
end

-- A resize by a corner that keeps the shape the rect had when it started (Shift): the side that changed
-- more decides, the other follows, within the minimum and the room there is. zone has e or w and n or s;
-- start is the rect before the resize. Returns the new rect.
function Geom.KeepShape(zone, x, y, w, h, start, minW, minH, maxW, maxH)
	if not ((zone.e or zone.w) and (zone.n or zone.s)) or start.w <= 0 or start.h <= 0 then return x, y, w, h end
	local ratio = start.w / start.h
	if math.abs(w - start.w) / start.w >= math.abs(h - start.h) / start.h then
		h = math.max(minH, math.Round(w / ratio))
	else
		w = math.max(minW, math.Round(h * ratio))
	end
	w, h = math.min(w, maxW), math.min(h, maxH)
	if zone.w then x = start.x + start.w - w end
	if zone.n then y = start.y + start.h - h end
	return x, y, w, h
end

-- The lines a rect lines up with: the area's edges and middle, and the other rects' edges, wherever one
-- of the rect's edges or its middle is on them. Returns the x of each vertical line and the y of each
-- horizontal one, for guides drawn while a window is moved or resized.
function Geom.GuideLines(rect, others, ux, uy, uw, uh)
	local xs, ys = { ux, ux + uw, ux + math.floor(uw / 2) }, { uy, uy + uh, uy + math.floor(uh / 2) }
	for _, o in ipairs(others) do
		xs[#xs + 1], xs[#xs + 2] = o.x, o.x + o.w
		ys[#ys + 1], ys[#ys + 2] = o.y, o.y + o.h
	end
	local outX, outY = {}, {}
	for _, v in ipairs(xs) do
		if v == rect.x or v == rect.x + rect.w or v == rect.x + math.floor(rect.w / 2) then outX[#outX + 1] = v end
	end
	for _, v in ipairs(ys) do
		if v == rect.y or v == rect.y + rect.h or v == rect.y + math.floor(rect.h / 2) then outY[#outY + 1] = v end
	end
	return outX, outY
end

-- Where a window dragged with the cursor at (mx, my) goes when let go there, if the cursor is within
-- margin of an edge of the area: the left or right half, a quarter in a corner, the whole area at the
-- top. Returns the rect and the zone's name, or nil.
function Geom.EdgeZone(mx, my, margin, ux, uy, uw, uh)
	local left, right = mx <= ux + margin, mx >= ux + uw - 1 - margin
	local top, bottom = my <= uy + margin, my >= uy + uh - 1 - margin
	local halfW, halfH = math.floor(uw / 2), math.floor(uh / 2)
	if (left or right) and (top or bottom) then
		return { x = left and ux or ux + uw - halfW, y = top and uy or uy + uh - halfH, w = halfW, h = halfH },
			(top and "n" or "s") .. (left and "w" or "e")
	elseif left or right then
		return { x = left and ux or ux + uw - halfW, y = uy, w = halfW, h = uh }, left and "w" or "e"
	elseif top then
		return { x = ux, y = uy, w = uw, h = uh }, "n"
	end
end

-- ── Panels ──────────────────────────────────────────────────


-- The panel a scroll panel draws its children on, or nil when parent is not a scroll panel. Asked of
-- other addons' panels, whose GetCanvas may be anything, so it is called under pcall.
function Util.CanvasOf(parent)
	if not isfunction(parent.GetCanvas) then return nil end
	local ok, canvas = pcall(parent.GetCanvas, parent)
	return ok and IsValid(canvas) and canvas or nil
end

-- Whether moves and resizes snap now: the setting, unless Alt is held.
function Util.Snapping()
	return PP.Settings.Get("snap") and not PP.Input.AltHeld()
end

-- Whether the screen point is on panel p.
function Util.Contains(p, x, y)
	local px, py = p:LocalToScreen(0, 0)
	return x >= px and y >= py and x < px + p:GetWide() and y < py + p:GetTall()
end

-- The panel just below a root (the world panel, or one of the HUD's) that p is in: its window.
function Util.TopOf(p)
	while IsValid(p:GetParent()) and IsValid(p:GetParent():GetParent()) do p = p:GetParent() end
	return p
end

-- Whether p itself is one of this addon's panels: one of our registered classes, or marked as ours.
function Util.IsOurPanel(p)
	return p.ppOurs or p.ppTakesKeyboard or (isstring(p.ClassName) and p.ClassName:sub(1, 12) == "PinnedPanels")
		or false
end

-- Whether p is one of ours, or inside one.
function Util.InOurPanel(p)
	while IsValid(p) do
		if Util.IsOurPanel(p) then return true end
		p = p:GetParent()
	end
	return false
end

-- Whether p and everything it is in are visible.
function Util.ShownToRoot(p)
	while IsValid(p) do
		if not p:IsVisible() then return false end
		p = p:GetParent()
	end
	return true
end

-- Whether p shows something: visible, not see-through, with a size. (Not whether what it is in shows.)
function Util.Drawn(p)
	return IsValid(p) and p:IsVisible() and p:GetAlpha() > 0 and p:GetWide() > 0 and p:GetTall() > 0
end

-- ── Colours ─────────────────────────────────────────────────
-- Whether two values hold the same data: tables compared key by key, whatever order they were made in.
function Util.SameData(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do
		if not Util.SameData(v, b[k]) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

-- Files store colours as [r, g, b, a] because JSON drops Color's metatable; convars store "r g b a".

function Util.Finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function channel(v, default)
	v = tonumber(v)
	if not Util.Finite(v) then return default end
	return math.Clamp(math.Round(v), 0, 255)
end

function Util.ArrayToColor(t)
	if not istable(t) then return nil end
	local r, g, b = channel(t[1]), channel(t[2]), channel(t[3])
	if not (r and g and b) then return nil end
	return Color(r, g, b, channel(t[4], 255))
end

function Util.ColorToArray(c)
	return { c.r, c.g, c.b, c.a }
end

function Util.StringToColor(s)
	if not isstring(s) then return nil end
	local parts = {}
	for n in s:gmatch("%S+") do parts[#parts + 1] = n end
	if #parts < 3 or #parts > 4 then return nil end
	return Util.ArrayToColor(parts)
end

function Util.ColorToString(c)
	return string.format("%d %d %d %d", c.r, c.g, c.b, c.a)
end

-- ── Text ────────────────────────────────────────────────────

-- Translated text for pinnedpanels.<key>; a bad format string returns the text unformatted.
function PP.L(key, ...)
	local text = language.GetPhrase("pinnedpanels." .. key):gsub("\\n", "\n")
	if select("#", ...) == 0 then return text end
	-- "{1}", "{2}": what is filled in, by its number, so a translation can put the pieces in the order
	-- its language wants (string.format's %s can only keep ours).
	if text:find("{%d}") then
		local args = { ... }
		return (text:gsub("{(%d)}", function(i)
			local v = args[tonumber(i)]
			if v ~= nil then return tostring(v) end
		end))
	end
	local ok, out = pcall(string.format, text, ...)
	return ok and out or text
end

-- A game phrase as the player reads it: "#tool.weld.name" in the current language. Text without the "#"
-- is returned as it is, unless lookupBare: then it is looked up too, and an unknown phrase comes back
-- as its key.
function Util.Phrase(text, lookupBare)
	if not isstring(text) or text == "" then return "" end
	local hashed = text:sub(1, 1) == "#"
	if not hashed and not lookupBare then return text end
	local key = hashed and text:sub(2) or text
	return language.GetPhrase(key)
end

-- A phrase with a number in it, in its form for one or for several: "<key>_one" or "<key>_many", with
-- the number as the first thing to fill in. (Languages with more forms than two share _many.)
function PP.LN(key, n, ...)
	return PP.L(key .. (n == 1 and "_one" or "_many"), n, ...)
end

-- A key as the player knows it. The game's own names are its config file's: the numpad's 0 is
-- "KP_INS", its Enter "KP_ENTER". Those are said as "Numpad 0", "Numpad Enter"; the rest in capitals.
local NUMPAD = {
	[KEY_PAD_DIVIDE] = "/",
	[KEY_PAD_MULTIPLY] = "*",
	[KEY_PAD_MINUS] = "-",
	[KEY_PAD_PLUS] = "+",
	[KEY_PAD_DECIMAL] = ".",
}
for i = 0, 9 do NUMPAD[KEY_PAD_0 + i] = tostring(i) end

function Util.KeyName(key)
	if NUMPAD[key] then return PP.L("key.numpad", NUMPAD[key]) end
	if key == KEY_PAD_ENTER then return PP.L("key.numpad", "ENTER") end
	return string.upper(input.GetKeyName(key) or "?")
end

-- Palette matching (v1): a substring scores its position; letters in order score behind any substring.
-- Lower is better; nil means no match. needle must be lower case.
function Util.Fuzzy(hay, needle)
	hay = hay:lower()
	local at = hay:find(needle, 1, true)
	if at then return at end
	local from = 1
	for i = 1, #needle do
		local found = hay:find(needle:sub(i, i), from, true)
		if not found then return nil end
		from = found + 1
	end
	return 500 + #hay
end

-- ── Replacing a global ──────────────────────────────────────
-- Two ways, and only these two: for the length of one call (WithOverride), or for good (InstallDetour).
-- The permanent ones are gui.EnableScreenClicker (input.lua), RegisterDermaMenuForClose (desktop.lua),
-- and vgui.Create, vgui.CreateFromTable and concommand.Run (trace.lua).

-- Our permanent detours, kept across reloads: name -> { wrapper = ours, raw = what it wraps }.
PP.detours = PP.detours or {}

-- tbl[key] becomes make(raw), where raw is the function there before us. Loaded again, our own wrapper
-- is replaced, not wrapped; another addon's wrapper put over ours since is kept under the new one.
-- name says which detour this is ("gui.EnableScreenClicker"). Returns raw, or nil when tbl[key] isn't
-- a function.
function Util.InstallDetour(tbl, key, name, make)
	local slot, current = PP.detours[name], tbl[key]
	if not isfunction(current) then return nil end
	local raw = (slot and current == slot.wrapper) and slot.raw or current
	local wrapper = make(raw)
	tbl[key] = wrapper
	PP.detours[name] = { wrapper = wrapper, raw = raw }
	return raw
end

-- tbl[key] is replacement while fn runs and the original comes back on every path. fn's errors are
-- printed and contained. Returns ok.
function Util.WithOverride(tbl, key, replacement, fn)
	local original = tbl[key]
	tbl[key] = replacement
	local ok, err = xpcall(fn, debug.traceback)
	tbl[key] = original
	if not ok then ErrorNoHalt("[Pinned Panels] " .. tostring(err) .. "\n") end
	return ok
end

-- Cuts text to at most max bytes without splitting a UTF-8 character: a broken tail is dropped.
function Util.Truncate(text, max)
	if #text <= max then return text end
	return (text:sub(1, max):gsub("[\192-\255][\128-\191]*$", ""))
end

-- Titles sort as they read: "Émetteur" with the E's, not after Z. The accented Latin letters of the
-- languages the addon is translated into, folded to their plain ones.
local FOLD = {}
for plain, accented in pairs({
	a = "àáâãäåąÀÁÂÃÄÅĄ", c = "çćÇĆ", e = "èéêëęÈÉÊËĘ", g = "ğĞ", i = "ìíîïıÌÍÎÏİ", l = "łŁ", n = "ñńÑŃ",
	o = "òóôõöøÒÓÔÕÖØ", s = "śşßŚŞ", u = "ùúûüÙÚÛÜ", y = "ýÿÝ", z = "źżŹŻ",
}) do
	for char in accented:gmatch(utf8.charpattern) do FOLD[char] = plain end
end
-- One whole character at a time (utf8.charpattern), so a letter of several bytes is looked up as one.
function Util.SortKey(title)
	return (title:gsub(utf8.charpattern, FOLD)):lower()
end

-- Sorts window records by their title as it reads, then by id. Each title is folded once, not once
-- per comparison.
function Util.SortByTitle(records)
	local keys = {}
	for _, record in ipairs(records) do keys[record] = Util.SortKey(PP.Layout.Title(record)) end
	table.sort(records, function(a, b)
		if keys[a] ~= keys[b] then return keys[a] < keys[b] end
		return a.id < b.id
	end)
	return records
end

-- ── Timing ──────────────────────────────────────────────────

-- Runs fn next frame, unless panel was given and is gone by then.
function Util.NextFrame(panel, fn)
	timer.Simple(0, function()
		if not panel or IsValid(panel) then fn() end
	end)
end
