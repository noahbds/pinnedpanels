-- Embed.MatchColours: a pinned window takes the colours of the window it holds.

local PP = PinnedPanels
local Embed = PP.Embed
local Layout = PP.Layout

-- A window that paints itself dark puts light text on it, which our own background would make
-- unreadable. So a pinned window takes the colours of the one it holds: what the emptied window paints
-- is drawn into a render target, once over black and once over white. Where the two agree it painted
-- that colour; where they differ as the clears do, it painted nothing. The body's and the title
-- strip's most common colours become the window's, unless the player has chosen colours already.

local PROBE_HOOK = "PinnedPanels.Embed.Colours"
local PROBE_COLS, PROBE_ROWS = 8, 5
local PROBE_SOLID = 0.5   -- less opaque than this isn't a background
local PROBE_SHARE = 1 / 3 -- of the samples that have to agree
local HEADER_SHADE = 18   -- how far a made-up header is from its background
local PROBE_DARK = 140    -- a header darker than this gets light text
local probing = {}        -- src -> true
local probeRT

-- The shell's Paint over a grey level, read at the points and at one point outside it (the clear itself,
-- as the target gives it back). Its own function, under pcall.
local function samplePaint(shell, w, h, shade, points, ref)
	render.PushRenderTarget(probeRT)
	render.Clear(shade, shade, shade, 255, true, true)
	cam.Start2D()
	-- Whatever was painted last left its alpha and its clipping behind: a ghosted shell's 0, a
	-- rectangle somewhere else on screen.
	local alpha = surface.GetAlphaMultiplier()
	local clipping = DisableClipping(true)
	surface.SetAlphaMultiplier(1)
	local ok = pcall(shell.Paint, shell, w, h)
	surface.SetAlphaMultiplier(alpha)
	DisableClipping(clipping)
	cam.End2D()
	local out
	if ok then
		render.CapturePixels()
		out = { ref = { render.ReadPixel(ref[1], ref[2]) } }
		for i, pt in ipairs(points) do out[i] = { render.ReadPixel(pt[1], pt[2]) } end
	end
	render.PopRenderTarget()
	return out
end

-- The most common painted colour at points[from..to], or nil when too little there was painted alike.
local function dominantColour(black, white, from, to)
	local span = math.max((white.ref[1] - black.ref[1] + white.ref[2] - black.ref[2] + white.ref[3] - black.ref[3]) / 3,
		1)
	local buckets, best = {}, nil
	for i = from, to do
		local b, w = black[i], white[i]
		local alpha = 1 - (w[1] - b[1] + w[2] - b[2] + w[3] - b[3]) / 3 / span
		if alpha >= PROBE_SOLID then
			-- A see-through background has no colour of its own on screen: it gets the one it shows
			-- over mid grey. (Dividing the blend out isn't exact here: the target doesn't blend linearly.)
			local r, g, bl = (b[1] + w[1]) / 2, (b[2] + w[2]) / 2, (b[3] + w[3]) / 2
			local key = math.floor(r / 8) * 1024 + math.floor(g / 8) * 32 + math.floor(bl / 8)
			local bucket = buckets[key] or { n = 0, r = 0, g = 0, b = 0 }
			buckets[key] = bucket
			bucket.n, bucket.r, bucket.g, bucket.b = bucket.n + 1, bucket.r + r, bucket.g + g, bucket.b + bl
			if not best or bucket.n > best.n then best = bucket end
		end
	end
	if not best or best.n < (to - from + 1) * PROBE_SHARE then return nil end
	return Color(math.Round(best.r / best.n), math.Round(best.g / best.n), math.Round(best.b / best.n))
end

local function probe(src)
	local embedEntry, record = Embed.live[src], Layout.Find(src)
	local shell = embedEntry and embedEntry.shell
	if not (embedEntry and record and embedEntry.mode == "embed" and IsValid(shell)
			and isfunction(shell.Paint)) then
		return
	end
	if #record.tabs ~= 1 or next(record.colors) ~= nil then return end
	local w, h = shell:GetSize()
	w, h = math.min(w, ScrW() - 2), math.min(h, ScrH() - 2)
	if w < PROBE_COLS or h < PROBE_ROWS then return end
	local _, top = shell:GetDockPadding()
	local strip = IsValid(shell.lblTitle) and top >= 8 and top < h / 2 and top or 0
	local points = {}
	for row = 1, PROBE_ROWS do
		for col = 1, PROBE_COLS do
			points[#points + 1] = { math.floor(w * (col - 0.5) / PROBE_COLS),
				math.floor(strip + (h - strip) * (row - 0.5) / PROBE_ROWS) }
		end
	end
	local body = #points
	for col = 1, strip > 0 and PROBE_COLS or 0 do
		points[#points + 1] = { math.floor(w * (col - 0.5) / PROBE_COLS), math.floor(strip / 2) }
	end
	-- Named by its size: a render target keeps the size it was made with, and the resolution can grow.
	probeRT = GetRenderTarget("PinnedPanelsProbe" .. ScrW() .. "x" .. ScrH(), ScrW(), ScrH())
	local ref = { w + 1, h + 1 }
	local black = samplePaint(shell, w, h, 0, points, ref)
	local white = black and samplePaint(shell, w, h, 255, points, ref)
	if not white then return end
	local bg = dominantColour(black, white, 1, body)
	if not bg then return end
	-- No strip of its own, or nothing painted there: a header a shade off its background.
	local header = body < #points and dominantColour(black, white, body + 1, #points)
	if not header then
		header = PP.Theme.Shade(bg, (bg.r + bg.g + bg.b) / 3 < PROBE_DARK and HEADER_SHADE or -HEADER_SHADE)
	end
	local light = (header.r * 299 + header.g * 587 + header.b * 114) / 1000 < PROBE_DARK
	Layout.SetColors(record.id,
		{ bg = bg, header = header, text = PP.Theme.Shade(light and PP.Theme.probeTextLight or PP.Theme.probeTextDark, 0) })
end

-- Drawing is only possible while the frame is drawn, so the look is taken in the next one.
local function probeSoon(src)
	if not Embed.live[src] then return end
	probing[src] = true
	hook.Add("PostRenderVGUI", PROBE_HOOK, function()
		hook.Remove("PostRenderVGUI", PROBE_HOOK)
		local list = probing
		probing = {}
		for shell in pairs(list) do
			local ok, err = pcall(probe, shell)
			if not ok then ErrorNoHalt("[Pinned Panels] " .. shell .. " colours: " .. tostring(err) .. "\n") end
		end
	end)
end
Embed.MatchColours = probeSoon
