-- Colour tokens, the UI scale and fonts for our own controls. Hosted tool panels keep GMod's
-- Default skin: windows never call SetSkin. Values keep the v1 look.

local PP = PinnedPanels
local Icons = PP.Icons
PP.Theme = PP.Theme or {}
local T = PP.Theme

-- Surfaces
T.bg = Color(30, 32, 40)
T.bgDark = Color(24, 26, 32)
T.bgDarker = Color(20, 22, 28)
T.header = Color(18, 20, 26)
T.headerLine = Color(35, 38, 46)
T.hover = Color(35, 38, 48)
T.categoryBg = Color(25, 28, 34)

-- Text
T.textBright = Color(240, 245, 255)
T.text = Color(220, 225, 235)
T.textLabel = Color(180, 190, 210)
T.textSubtle = Color(140, 150, 165)
T.textMuted = Color(110, 120, 135)

-- Meaning
T.accent = Color(60, 140, 255)
T.success = Color(60, 200, 80)
T.danger = Color(220, 80, 80)
T.warning = Color(255, 180, 60, 200)
T.idle = Color(70, 75, 90)

-- Pinned / not pinned: list rows and the pin button
T.rowOn, T.rowOnHover = Color(18, 48, 18, 220), Color(25, 65, 25)
T.rowOff, T.rowOffHover = Color(26, 26, 40, 200), Color(38, 38, 58)
T.button, T.buttonHover, T.buttonText, T.buttonOutline = Color(35, 40, 55), Color(55, 65, 90), Color(160, 175, 210),
	Color(50, 55, 80)
T.buttonOn, T.buttonOnHover, T.buttonOnText, T.buttonOnOutline = Color(30, 80, 30), Color(50, 110, 50),
	Color(100, 230, 110), Color(40, 120, 40)

-- Text entries
T.inputBg, T.inputBorder, T.inputText, T.inputCursor = Color(18, 20, 28), Color(50, 55, 75), Color(210, 215, 230),
	Color(50, 100, 200, 150)

-- A pinned window's chrome, in design pixels (drawn through T.S): its header, and the edge around and
-- the gap above its content. Wherever a window's outer size is worked out from its content, these say how.
T.WINDOW_HEADER, T.WINDOW_EDGE, T.WINDOW_GAP = 24, 5, 4

-- Window chrome
T.chromeHover = Color(255, 255, 255, 34)
T.chromeClose = Color(210, 60, 60, 225)
T.chromeInteractive = Color(60, 200, 120, 120)

-- Cursor-mode banner
T.hudBg, T.hudBorder, T.hudText = Color(0, 0, 0, 190), Color(60, 200, 120), Color(60, 230, 130)

-- Tabs of multi-tab windows; accent when a window has none of its own
T.groupAccent = Color(255, 200, 60)
T.tabActive, T.tabIdle = Color(40, 44, 52), Color(20, 22, 28)

-- Taskbar entries (the bar's own colours are settings)
T.taskbarBorder, T.taskbarEntry, T.taskbarEntryHover = Color(50, 55, 75, 180), Color(40, 44, 55, 200),
	Color(55, 65, 85, 230)

-- Dialogs, cards and list rows
T.popupBg, T.popupHeader, T.popupBorder = Color(22, 24, 32), Color(28, 30, 40), Color(60, 140, 255, 100)
T.card, T.cardHeader, T.rowHover = Color(40, 44, 52), Color(25, 28, 34), Color(50, 55, 65)
T.dangerBg, T.dangerHover, T.dangerText = Color(140, 35, 35), Color(180, 50, 50), Color(240, 200, 200)
-- The accent as text on a dark card: the accent itself is a fill colour and too dark to read there.
T.cardAction = Color(120, 185, 255)

-- Crop editor
T.cropShade = Color(0, 0, 0, 160)

-- A window being moved: the lines it lines up with, and where it would be tiled at a screen edge
T.snapGuide, T.tileFill = Color(255, 200, 60, 180), Color(60, 140, 255, 45)

-- What a click would pin, outlined and filled on screen: the picker and the pin button
T.pickOutline, T.pickFill = Color(60, 200, 255), Color(60, 200, 255, 30)

-- Accents new named groups take in turn, and the Layout page's colours for windows without one
T.GROUP_ACCENTS = {
	Color(255, 200, 60), Color(60, 200, 255), Color(200, 100, 255), Color(100, 255, 150),
	Color(255, 120, 100), Color(255, 160, 220), Color(160, 220, 80), Color(80, 220, 220),
}
T.PREVIEW_COLORS = {
	Color(80, 160, 255), Color(80, 220, 120), Color(255, 170, 60), Color(220, 80, 80),
	Color(180, 80, 220), Color(80, 210, 210), Color(255, 120, 170), Color(160, 200, 80),
}

-- The Layout page's miniature screen
T.screenBg, T.screenFill, T.screenBorder = Color(8, 8, 16), Color(20, 20, 34), Color(50, 80, 140)
T.screenLabel, T.screenShadow, T.screenCoords, T.screenGuide = Color(60, 80, 130), Color(0, 0, 0, 100),
	Color(255, 255, 255, 80), Color(255, 200, 60, 180)
T.screenCropLabel = Color(255, 210, 110, 230)

-- Text on a window whose colours were taken from its addon: light on a dark header, dark on a light one
T.probeTextLight, T.probeTextDark = Color(240, 240, 240), Color(30, 30, 30)

-- The console's "[Pinned Panels]" before a problem
T.consoleWarn = Color(255, 120, 120)

-- c made lighter (d > 0) or darker by d on each channel, written into out (a Color the caller keeps, so
-- painting makes no garbage) or into a new Color. Hover and pressed shades are made with it rather
-- than stored.
function T.Shade(c, d, out, dg, db)
	out = out or Color(0, 0, 0)
	out.r = math.Clamp(c.r + d, 0, 255)
	out.g = math.Clamp(c.g + (dg or d), 0, 255)
	out.b = math.Clamp(c.b + (db or d), 0, 255)
	out.a = c.a
	return out
end

-- How much a window's header lights up while windows take the mouse: towards blue, so it reads as "on".
T.INTERACTIVE_LIFT = { 12, 20, 35 }

-- Keyboard navigation: window focus, focus inside a window, the focused control, a control being adjusted
T.focusRing, T.navRing, T.navElement, T.navSelected = Color(90, 200, 255), Color(255, 50, 50), Color(0, 200, 255),
	Color(0, 255, 0)
T.hintBg, T.hintText = Color(150, 30, 30, 235), Color(255, 225, 225)

-- Icon materials are made once per path and never while painting.
local icons = {}
function T.Icon(path)
	icons[path] = icons[path] or Material(path)
	return icons[path]
end

-- What kind of thing a pin is, said the same way everywhere it is listed (the Pinned and Seen pages, the
-- taskbar): a word, an icon and a colour. Keyed by Layout.Kind.
T.KIND = {
	group = { label = "kind.group", icon = Icons.group, color = T.success },
	creation = { label = "kind.content", icon = Icons.content, color = T.success },
	tool = { label = "kind.tool", icon = Icons.tool, color = T.accent },
	active = { label = "kind.tool", icon = Icons.activeTool, color = T.accent },
	adopt = { label = "kind.embedded", icon = Icons.embedded, color = T.warning },
	postprocess = { label = "kind.widget", icon = Icons.widget, color = T.accent },
	quick = { label = "kind.quick", icon = Icons.quick, color = T.accent },
}

-- ── Text that fits ──────────────────────────────────────────
-- Nothing we draw runs past the box it is in: a line is cut with "…" or wrapped, by these two. Both
-- are asked every frame from Paint, so their answers are kept.

-- One character less, whole: text cut in the middle of an accented letter draws as a box.
local function chop(s)
	s = s:sub(1, -2)
	while #s > 0 and s:byte(-1) >= 0x80 and s:byte(-1) < 0xC0 do s = s:sub(1, -2) end
	if #s > 0 and s:byte(-1) >= 0xC0 then s = s:sub(1, -2) end
	return s
end

-- Answers kept by kind ("fit" or "wrap"), font, room and text: looked up without building a key
-- string, since both are asked every frame for every label. Forgotten all at once past FITTED_MAX.
local FITTED_MAX = 600
local fitted, fittedCount = {}, 0
local function cacheFor(kind, font, room)
	if fittedCount > FITTED_MAX then fitted, fittedCount = {}, 0 end
	local byKind = fitted[kind]
	if not byKind then
		byKind = {}; fitted[kind] = byKind
	end
	local byFont = byKind[font]
	if not byFont then
		byFont = {}; byKind[font] = byFont
	end
	local byRoom = byFont[room]
	if not byRoom then
		byRoom = {}; byFont[room] = byRoom
	end
	return byRoom
end
local function keep(cache, text, value)
	cache[text] = value
	fittedCount = fittedCount + 1
	return value
end

-- text, cut to room pixels in font with "…" when it is longer. "" when not even that fits.
function T.Fit(text, font, room)
	room = math.floor(room)
	local cache = cacheFor("fit", font, room)
	local out = cache[text]
	if out then return out end
	surface.SetFont(font)
	if surface.GetTextSize(text) <= room then return keep(cache, text, text) end
	local cut = text
	while #cut > 0 and surface.GetTextSize(cut .. "…") > room do cut = chop(cut) end
	cut = cut:gsub("%s+$", "")
	return keep(cache, text, #cut > 0 and cut .. "…" or "")
end

-- text as lines no wider than room pixels in font, broken at spaces (a word longer than a line is cut).
function T.Wrap(text, font, room)
	room = math.floor(room)
	local cache = cacheFor("wrap", font, room)
	local out = cache[text]
	if out then return out end
	surface.SetFont(font)
	local lines, line = {}, ""
	for word in text:gmatch("%S+") do
		local try = line == "" and word or (line .. " " .. word)
		if surface.GetTextSize(try) <= room then
			line = try
		else
			if line ~= "" then lines[#lines + 1] = line end
			line = surface.GetTextSize(word) <= room and word or T.Fit(word, font, room)
		end
	end
	if line ~= "" then lines[#lines + 1] = line end
	return keep(cache, text, lines)
end

-- A note in the middle of a box of w by h, on a quiet plate so it reads over anything: the long text
-- wrapped if it fits, else the short one, else nothing but the plate's tint.
function T.Note(w, h, long, short)
	local font, lh, pad = T.FONT_DEFAULT, T.S(15), T.S(6)
	surface.SetDrawColor(T.noteTint)
	surface.DrawRect(0, 0, w, h)
	local lines = w > pad * 4 and T.Wrap(long, font, w - pad * 4) or {}
	if #lines == 0 or #lines * lh + pad * 2 > h or #lines > 4 then
		lines = {}
		if short and h >= lh + 2 then
			surface.SetFont(font)
			if surface.GetTextSize(short) + pad * 2 <= w then lines[1] = short end
		end
	end
	if #lines == 0 then return end
	surface.SetFont(font)
	local widest = 0
	for _, l in ipairs(lines) do widest = math.max(widest, (surface.GetTextSize(l))) end
	local bw, bh = math.min(widest + pad * 2, w), math.min(#lines * lh + pad, h)
	draw.RoundedBox(T.S(4), math.floor((w - bw) / 2), math.floor((h - bh) / 2), bw, bh, T.notePlate)
	local y = math.floor((h - #lines * lh) / 2)
	for i, l in ipairs(lines) do
		draw.SimpleText(l, font, w / 2, y + (i - 1) * lh + lh / 2, T.noteText, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
end

T.noteTint, T.notePlate, T.noteText = Color(0, 0, 0, 40), Color(18, 20, 26, 215), Color(205, 212, 226)

-- Command palette
T.paletteSelected, T.paletteFooter = Color(42, 72, 116), Color(16, 18, 24)

-- What the mouse wheel chooses from, on the picker's card and the pin button's: a mouse, "Scroll to
-- choose", "3 / 15", then the choices themselves with the one a click would pin lit. A line of text
-- saying the wheel did something was read by nobody; a list with one row lit asks to be scrolled.
local CHOICE_ROWS, CHOICE_H, CHOICE_HEAD = 7, 18, 24

function T.ChoicesSize(names, header)
	local S = T.S
	surface.SetFont(T.FONT_BOLD)
	local widest = surface.GetTextSize(header) + S(22) + surface.GetTextSize(#names .. " / " .. #names) + S(16)
	for _, name in ipairs(names) do widest = math.max(widest, surface.GetTextSize(name) + S(16)) end
	return widest, S(CHOICE_HEAD) + math.min(#names, CHOICE_ROWS) * S(CHOICE_H) + S(2)
end

function T.DrawChoices(x, y, w, names, index, header)
	local S = T.S
	local head, rowH = S(CHOICE_HEAD), S(CHOICE_H)
	surface.SetDrawColor(T.popupBorder)
	surface.DrawRect(x, y, w, 1)
	surface.SetMaterial(T.Icon(Icons.wheel))
	surface.SetDrawColor(255, 255, 255, 255)
	surface.DrawTexturedRect(x, y + S(5), S(16), S(16))
	draw.SimpleText(header, T.FONT_BOLD, x + S(22), y + S(13), T.cardAction, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	draw.SimpleText(index .. " / " .. #names, T.FONT_DEFAULT, x + w, y + S(13), T.textSubtle, TEXT_ALIGN_RIGHT,
		TEXT_ALIGN_CENTER)
	-- The rows around the lit one, when there are more than fit.
	local first = math.Clamp(index - math.floor(CHOICE_ROWS / 2), 1, math.max(1, #names - CHOICE_ROWS + 1))
	for row = 0, math.min(#names, CHOICE_ROWS) - 1 do
		local i = first + row
		local ry = y + head + row * rowH
		local lit = i == index
		if lit then draw.RoundedBox(S(3), x, ry, w, rowH, T.paletteSelected) end
		local font = lit and T.FONT_BOLD or T.FONT_DEFAULT
		draw.SimpleText(T.Fit(names[i], font, w - S(16)), font, x + S(8), ry + rowH / 2, lit and T.textBright
			or T.textSubtle, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end
end

T.FONT_BANNER = "PinnedPanels.Banner"
T.FONT_TASKBAR = "PinnedPanels.Taskbar"
T.FONT_PALETTE_ITEM = "PinnedPanels.PaletteItem"
T.FONT_PALETTE_SUB = "PinnedPanels.PaletteSub"
T.FONT_PALETTE_QUERY = "PinnedPanels.PaletteQuery"
-- Derma's DermaDefault and DermaDefaultBold, at our scale. Hosted tool panels keep Derma's own.
T.FONT_DEFAULT = "PinnedPanels.Default"
T.FONT_BOLD = "PinnedPanels.Bold"

-- ── Scale ───────────────────────────────────────────────────
-- Sizes are written as pixels on a 1080-line screen and drawn T.scale times that, through T.S: "auto"
-- follows the screen's height (from AUTO_MIN to AUTO_MAX), or the player picks one (setting uiScale).
-- Fonts are made again only when the scale changes, never while painting.
local AUTO_MIN, AUTO_MAX = 0.75, 2
local DESIGN_LINES = 1080
T.scale = T.scale or 1

function T.ScaleFor(setting, screenHeight)
	if setting == "auto" then return math.Clamp((screenHeight or ScrH()) / DESIGN_LINES, AUTO_MIN, AUTO_MAX) end
	return (tonumber(setting) or 100) / 100
end

-- Design pixels to screen pixels. Anything that isn't zero stays at least one pixel.
function T.S(px)
	if px == 0 then return 0 end
	local v = math.Round(px * T.scale)
	if v == 0 then return px > 0 and 1 or -1 end
	return v
end

-- Every font is made with extended = true: without it only Latin-1 letters draw, and Polish, Turkish,
-- Russian and Chinese, four of the languages we ship, would lose theirs. Linux has none of these
-- faces, so there every font is DejaVu Sans, a size up, as Derma's own fonts are (derma/init.lua).
local FONTS = {
	[T.FONT_DEFAULT] = { font = "Tahoma", size = 13, weight = 500 },
	[T.FONT_BOLD] = { font = "Tahoma", size = 13, weight = 800 },
	[T.FONT_BANNER] = { font = "Tahoma", size = 14, weight = 600 },
	[T.FONT_TASKBAR] = { font = "Tahoma", size = 13, weight = 500 },
	[T.FONT_PALETTE_ITEM] = { font = "Roboto", size = 17, weight = 500 },
	[T.FONT_PALETTE_SUB] = { font = "Roboto", size = 12, weight = 400 },
	[T.FONT_PALETTE_QUERY] = { font = "Roboto", size = 20, weight = 400 },
}
local LINUX_FACE, LINUX_GROW = "DejaVu Sans", 1

local function makeFonts()
	local linux = system.IsLinux()
	for name, data in pairs(FONTS) do
		surface.CreateFont(name, {
			font = linux and LINUX_FACE or data.font,
			size = T.S(data.size + (linux and LINUX_GROW or 0)),
			weight = data.weight,
			extended = true,
		})
	end
end

-- The scale from the setting and the screen; fonts, kept measurements and everything sized by it follow
-- (PinnedPanelsScaleChanged).
function T.ApplyScale(screenHeight)
	local scale = T.ScaleFor(PP.Settings.Get("uiScale"), screenHeight)
	local changed = scale ~= T.scale or not T.fontsMade
	T.scale = scale
	if not changed then return end
	makeFonts()
	T.fontsMade = true
	fitted, fittedCount = {}, 0
	hook.Run("PinnedPanelsScaleChanged", scale)
end

T.ApplyScale()

hook.Add("OnScreenSizeChanged", "PinnedPanels.Theme", function(_, _, _, newH) T.ApplyScale(newH) end)
hook.Add("PinnedPanelsSettingChanged", "PinnedPanels.Theme", function(key)
	if key == "uiScale" then T.ApplyScale() end
end)
