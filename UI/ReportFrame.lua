-- /cq report: the report text in a selectable box, ready to copy into a bug report.
-- Created on first use.

local _, ns = ...
local L = ns.L
local UI = ns.UI

local WIDTH, HEIGHT = 520, 420
local frame

local function create()
    frame = CreateFrame("Frame", "CompletionistQReportFrame", UIParent, "ButtonFrameTemplate")
    ButtonFrameTemplate_HidePortrait(frame)
    frame:SetTitle(L.REPORT_TITLE)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:Hide()
    tinsert(UISpecialFrames, frame:GetName())   -- Escape closes it

    frame.Hint = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.Hint:SetPoint("TOPLEFT", 14, -32)
    frame.Hint:SetPoint("RIGHT", -14, 0)
    frame.Hint:SetJustifyH("LEFT")
    frame.Hint:SetText(L.REPORT_HINT)

    frame.Inset:ClearAllPoints()
    frame.Inset:SetPoint("TOPLEFT", 9, -58)
    frame.Inset:SetPoint("BOTTOMRIGHT", -6, 6)

    -- Blizzard's multi-line input: scrolls, and keeps the text selectable.
    local scroll = CreateFrame("ScrollFrame", nil, frame.Inset, "InputScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 10, -10)
    scroll:SetPoint("BOTTOMRIGHT", -26, 10)
    scroll.CharCount:Hide()
    local box = scroll.EditBox
    box:SetFontObject("ChatFontNormal")
    box:SetAutoFocus(false)
    box:SetScript("OnEscapePressed", function() frame:Hide() end)
    -- The text is a snapshot: typing into it would only confuse a copy. Hooks, not
    -- SetScript, so the template's own scrolling keeps working.
    box:HookScript("OnTextChanged", function(self, userInput)
        if userInput and frame.text then
            self:SetText(frame.text)
            self:HighlightText()
        end
    end)
    box:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
    frame.Box = box
    frame.Scroll = scroll
    -- The template sizes the box from the scroll frame's width at load, before it has one.
    frame:SetScript("OnShow", function()
        -- Anchored frames may not report a width yet on their very first show; fall back to the known layout.
        local width = scroll:GetWidth()
        if not width or width < 50 then width = WIDTH - 9 - 6 - 10 - 26 end
        box:SetWidth(width - 18)
        box:SetText(frame.text or "")
        box:SetCursorPosition(0)
        box:SetFocus()
        box:HighlightText()
    end)
end

function UI:ShowReport()
    if not frame then create() end
    frame.text = ns.Report.Build()
    if frame:IsShown() then
        frame.Box:SetText(frame.text)
        frame.Box:HighlightText()
    else
        frame:Show()
    end
end
