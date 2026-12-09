-- Minimap button: the classic round icon on the minimap's edge, beside the addon drawer entry.
-- Left-click toggles the window, right-click opens settings (as the drawer entry does), and
-- dragging moves it around the edge. db.minimap keeps { hide, angle }.
--
-- Art: Blizzard's own minimap-button textures (tracking ring, round background, zoom-button
-- highlight) and round portrait mask. Forever's UI loads all of them itself (QueueStatusFrame,
-- Minimap.xml, the world map's tracking pin button), so they exist on this client. Sizes and
-- placement follow LibDBIcon, so the button lines up with other addons' minimap buttons.
-- Performance: built at login, and only if shown; the OnUpdate that follows the cursor exists
-- only while the button is being dragged.

local _, ns = ...
local L = ns.L

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local ICON = "Interface\\Icons\\INV_Misc_Map_01"   -- the TOC's IconTexture
local SIZE = 31
local EDGE_OFFSET = 5     -- the button's centre sits this far outside the minimap's edge
local CORNER_INSET = 10   -- on a square corner, pulls the button in from the very corner

local cos, sin, sqrt, rad, deg, atan2 = math.cos, math.sin, math.sqrt, math.rad, math.deg, math.atan2
local min, max = math.min, math.max

local button, icon

-- Which quadrants of each minimap shape are round, in quadrant() order: bottom-right,
-- bottom-left, top-right, top-left. The names are what minimap addons return from the optional
-- GetMinimapShape global (the default minimap defines none: it is round); LibDBIcon uses the same table.
local ROUND_QUADRANTS = {
    ["ROUND"] = { true, true, true, true },
    ["SQUARE"] = { false, false, false, false },
    ["CORNER-TOPLEFT"] = { false, false, false, true },
    ["CORNER-TOPRIGHT"] = { false, false, true, false },
    ["CORNER-BOTTOMLEFT"] = { false, true, false, false },
    ["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
    ["SIDE-LEFT"] = { false, true, false, true },
    ["SIDE-RIGHT"] = { true, false, true, false },
    ["SIDE-TOP"] = { false, false, true, true },
    ["SIDE-BOTTOM"] = { true, true, false, false },
    ["TRICORNER-TOPLEFT"] = { false, true, true, true },
    ["TRICORNER-TOPRIGHT"] = { true, false, true, true },
    ["TRICORNER-BOTTOMLEFT"] = { true, true, false, true },
    ["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}

local function quadrant(x, y)
    local q = 1
    if x < 0 then q = q + 1 end
    if y > 0 then q = q + 2 end
    return q
end

--- Puts the button on the minimap's edge at `angle` degrees (0 = right, counter-clockwise).
local function place(angle)
    local a = rad(angle)
    local x, y = cos(a), sin(a)
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    local round = ROUND_QUADRANTS[shape] or ROUND_QUADRANTS.ROUND
    local w = Minimap:GetWidth() / 2 + EDGE_OFFSET
    local h = Minimap:GetHeight() / 2 + EDGE_OFFSET
    if round[quadrant(x, y)] then
        x, y = x * w, y * h
    else
        -- A square corner: go out along the diagonal, then clamp onto the straight edges.
        local dw, dh = sqrt(2 * w * w) - CORNER_INSET, sqrt(2 * h * h) - CORNER_INSET
        x = max(-w, min(x * dw, w))
        y = max(-h, min(y * dh, h))
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function savedAngle()
    return tonumber(ns.db.minimap.angle) or ns.defaults.minimap.angle
end

-------------------------------------------------------------------------------
-- Dragging
-------------------------------------------------------------------------------

local dragAngle

-- The cursor comes in screen pixels; divided by the minimap's effective scale it is in the
-- same units as the minimap's centre.
local function followCursor()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    dragAngle = deg(atan2(cy / scale - my, cx / scale - mx)) % 360
    place(dragAngle)
end

local function onDragStart(self)
    dragAngle = nil
    GameTooltip_Hide()
    self:LockHighlight()   -- the cursor leaves the button while it catches up
    self:SetScript("OnUpdate", followCursor)
end

local function onDragStop(self)
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
    if dragAngle then ns.db.minimap.angle = dragAngle end
end

-------------------------------------------------------------------------------
-- Button
-------------------------------------------------------------------------------

local function onEnter(self)
    if self:GetScript("OnUpdate") then return end   -- no tooltip while dragging
    ns.LauncherTooltip(self, L.MINIMAP_DRAG_HINT)
end

local function create()
    button = CreateFrame("Button", "CompletionistQMinimapButton", Minimap)
    button:SetSize(SIZE, SIZE)
    -- Minimap's border art is a child frame of Minimap too; MEDIUM strata keeps the button above it.
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetSize(20, 20)
    background:SetPoint("TOPLEFT", 7, -5)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

    icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    icon:SetTexture(ICON)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)   -- trims the icon's own square frame
    local mask = button:CreateMaskTexture()
    mask:SetAllPoints(icon)
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    icon:AddMaskTexture(mask)

    local ring = button:CreateTexture(nil, "OVERLAY")
    ring:SetSize(53, 53)
    ring:SetPoint("TOPLEFT")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    button:SetScript("OnClick", function(_, mouseButton) ns.LauncherClick(mouseButton) end)
    button:SetScript("OnEnter", onEnter)
    button:SetScript("OnLeave", GameTooltip_Hide)
    -- Pressed, the icon sinks by a pixel, as in Blizzard's MiniMapButtonTemplate.
    button:SetScript("OnMouseDown", function() icon:SetPoint("TOPLEFT", 8, -7) end)
    button:SetScript("OnMouseUp", function() icon:SetPoint("TOPLEFT", 7, -6) end)
    button:SetScript("OnDragStart", onDragStart)
    button:SetScript("OnDragStop", onDragStop)

    place(savedAngle())
end

local function apply()
    local show = not ns.db.minimap.hide
    if show and not button then create() end
    if button then button:SetShown(show) end
end

--- The setting: whether the button should show.
function MinimapButton:GetVisible()
    return not ns.db.minimap.hide
end

--- Shows or hides the button now, and remembers it.
function MinimapButton:SetVisible(show)
    ns.db.minimap.hide = not show
    apply()
end

ns:On("LOGIN", apply)
