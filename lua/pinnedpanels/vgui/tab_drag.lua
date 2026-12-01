-- Dragging a tab, or a source from the hub's catalog, onto the windows. What is dragged follows the
-- cursor as its title, and where it would go is marked:
--   on a window's tabs (its strip, or its header): there, at the place under the cursor;
--   on a window's body: at the end of its tabs;
--   on its own window's strip: moved to that place;
--   on nothing: a tab becomes a window of its own where it is dropped, a source is pinned there.
-- A window holds MAX_TABS at most: one that is full refuses, and says so. Started by the tab strip
-- (tabs.lua) and the catalog rows (hub_catalog.lua), which hold the mouse while it lasts.

local PP = PinnedPanels
local Layout, Desktop, Theme = PP.Layout, PP.Desktop, PP.Theme
local S = Theme.S

PP.TabDrag = PP.TabDrag or {}
local TabDrag = PP.TabDrag

local START = 6 -- design pixels the cursor moves before a press becomes a drag

-- What is being dragged: { fromId, index } for a tab, { src } for a source, and its title.
TabDrag.active = nil

function TabDrag.Moved(pressX, pressY)
	local mx, my = input.GetCursorPos()
	return math.abs(mx - pressX) + math.abs(my - pressY) >= S(START)
end

-- The pinned window under a screen point, the front-most one; whether the point is on its tabs (its
-- strip, or its header when it has none showing), and the index a tab dropped there would take.
function TabDrag.TargetAt(mx, my)
	local best, bestOrder
	for id, windowPanel in pairs(Desktop.panels) do
		if IsValid(windowPanel) and windowPanel:IsVisible() then
			local x, y = windowPanel:LocalToScreen(0, 0)
			local w, h = windowPanel:GetSize()
			local order = Desktop.stack[id] or 0
			if mx >= x and mx < x + w and my >= y and my < y + h and (not best or order > bestOrder) then
				best, bestOrder = windowPanel, order
			end
		end
	end
	if not best then return nil end
	local record = Layout.Get(best.id)
	if not record then return nil end
	local strip = best.strip
	local _, wy = best:LocalToScreen(0, 0)
	local onHeader = my < wy + S(Theme.WINDOW_HEADER)
	if IsValid(strip) and strip:IsVisible() then
		local sx, sy = strip:LocalToScreen(0, 0)
		if onHeader or (my >= sy and my < sy + strip:GetTall()) then
			return best.id, best, true, strip:InsertIndex(mx - sx), strip
		end
	elseif onHeader then
		return best.id, best, true, #record.tabs + 1
	end
	return best.id, best, false, #record.tabs + 1
end

function TabDrag.Start(drag)
	TabDrag.active = drag
	surface.SetFont(Theme.FONT_BOLD)
	drag.textW = surface.GetTextSize(drag.title)
end

function TabDrag.Cancel()
	TabDrag.active = nil
end

-- The new window a dropped tab or source becomes: under the cursor, its header where the cursor is.
local function placeAt(id, mx, my)
	local record = Layout.Get(id)
	if not record then return end
	Layout.SetGeometry(id, mx - math.floor(record.w / 2), my - math.floor(S(Theme.WINDOW_HEADER) / 2), record.w,
		record.h)
	Desktop.Front(id)
end

local function full()
	PP.Notify("error", PP.L("group.full", PP.Limits.MAX_TABS))
end

-- Lets go where the cursor is. Returns the window the tab or source is in now, or nil.
function TabDrag.Drop()
	local drag = TabDrag.active
	TabDrag.active = nil
	if not drag then return nil end
	local mx, my = input.GetCursorPos()
	local id, _, onTabs, at = TabDrag.TargetAt(mx, my)

	if drag.src then
		if Layout.Find(drag.src) then return nil end -- pinned already, by the time it was dropped
		local made = Desktop.PinSource(drag.src)
		if not made or not Layout.Get(made) then return nil end
		if not id then
			placeAt(made, mx, my)
			return made
		end
		if not Layout.MoveTab(made, 1, id, at) then
			full()
			return made
		end
		Layout.Activate(id, math.min(at, #Layout.Get(id).tabs))
		Desktop.Front(id)
		return id
	end

	local from, index = drag.fromId, drag.index
	if not Layout.Get(from) then return nil end
	if id == from then
		if not onTabs then return from end
		-- Taking the tab out first moves every tab after it one place to the left.
		if at > index then at = at - 1 end
		Layout.MoveTab(from, index, from, at)
		return from
	end
	if id then
		if not Layout.MoveTab(from, index, id, at) then
			full()
			return nil
		end
		Layout.Activate(id, math.min(at, #Layout.Get(id).tabs))
		Desktop.Front(id)
		return id
	end
	local made = Layout.MoveTab(from, index, nil)
	if made then placeAt(made, mx, my) end
	return made
end

-- The title under the cursor and the mark where it would go, over everything.
hook.Add("DrawOverlay", "PinnedPanels.TabDrag", function()
	local drag = TabDrag.active
	if not drag then return end
	local mx, my = input.GetCursorPos()
	local id, windowPanel, onTabs, at, strip = TabDrag.TargetAt(mx, my)
	local refuses = id and id ~= drag.fromId and #Layout.Get(id).tabs >= PP.Limits.MAX_TABS
	local mark = refuses and Theme.danger or Theme.accent
	if id and onTabs and strip then
		local x = strip:InsertX(at)
		local sx, sy = strip:LocalToScreen(x, 0)
		surface.SetDrawColor(mark)
		surface.DrawRect(sx - S(1), sy, S(3), strip:GetTall())
	elseif id and (id ~= drag.fromId or onTabs) then
		local x, y = windowPanel:LocalToScreen(0, 0)
		local ring = S(2)
		surface.SetDrawColor(mark)
		surface.DrawOutlinedRect(x, y, windowPanel:GetWide(), windowPanel:GetTall(), ring)
	end
	local pad, h = S(8), S(22)
	local w = drag.textW + pad * 2
	local x, y = mx + S(12), my + S(12)
	draw.RoundedBox(S(4), x, y, w, h, Theme.popupBg)
	surface.SetDrawColor(mark)
	surface.DrawOutlinedRect(x, y, w, h, 1)
	draw.SimpleText(drag.title, Theme.FONT_BOLD, x + pad, y + h / 2, Theme.textBright, TEXT_ALIGN_LEFT,
		TEXT_ALIGN_CENTER)
end)
