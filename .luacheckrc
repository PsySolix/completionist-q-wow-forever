std = "lua51"
max_line_length = 140
codes = true
self = false  -- methods without self use are fine
exclude_files = { ".release/", "tests/", "tools/" }

-- Globals this addon defines.
globals = {
    "CompletionistQDB", "CompletionistQCharDB",
    "SLASH_COMPLETIONISTQ1", "SLASH_COMPLETIONISTQ2", "SlashCmdList",
    "CompletionistQ_OnAddonCompartmentClick",
    "CompletionistQ_OnAddonCompartmentEnter",
    "CompletionistQ_OnAddonCompartmentLeave",
    "UISpecialFrames",
}

-- WoW API used (read-only).
read_globals = {
    "C_AddOns", "C_Map", "C_QuestLog", "C_SuperTrack", "C_Texture", "C_Timer",
    "CreateDataProvider", "CreateFrame", "CreateScrollBoxListLinearView", "CreateVector2D",
    "DEFAULT_CHAT_FRAME", "Enum", "GameTooltip", "GameTooltip_AddBlankLineToTooltip",
    "GameTooltip_AddDisabledLine", "GameTooltip_AddInstructionLine", "GameTooltip_AddNormalLine",
    "GameTooltip_Hide", "GameTooltip_SetTitle", "GetQuestDifficultyColor", "GetQuestUiMapID", "GetTime",
    "GRAY_FONT_COLOR", "HIGHLIGHT_FONT_COLOR", "InCombatLockdown", "MenuUtil",
    "MinimalSliderWithSteppersMixin", "NORMAL_FONT_COLOR", "OpenWorldMap", "PlaySound",
    "ScrollBoxConstants", "ScrollUtil", "Settings", "SOUNDKIT", "UIParent", "UiMapPoint",
    "Minimap", "GetCursorPosition",
    "ButtonFrameTemplate_HidePortrait", "tinsert", "wipe",
    "UnitFactionGroup", "geterrorhandler", "GetBuildInfo", "GetLocale",
    -- Optional integrations
    "ShortestPathForever", "TomTom",
    "GetMinimapShape",   -- defined by square-minimap addons, never by the client
}
