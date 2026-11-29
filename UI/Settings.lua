-- Settings panel (Game Menu > Options > AddOns > Completionist Q).
-- Uses the 11.0.2+ Settings API, bound directly to CompletionistQDB.

local _, ns = ...
local L = ns.L

local category

local function register()
    if not Settings or not Settings.RegisterVerticalLayoutCategory then return end
    local db = ns.db
    category = Settings.RegisterVerticalLayoutCategory(L.ADDON_TITLE)

    local function add(key, varType, name, default)
        return Settings.RegisterAddOnSetting(category, "CompletionistQ_" .. key, key, db, varType, name, default)
    end

    -- Waypoint method
    local provider = add("provider", Settings.VarType.String, L.SETTING_PROVIDER, ns.defaults.provider)
    Settings.CreateDropdown(category, provider, function()
        local c = Settings.CreateControlTextContainer()
        c:Add("auto", L.PROVIDER_AUTO)
        for _, key in ipairs(ns.Waypoints.order) do
            local p = ns.Waypoints.providers[key]
            local label = p.label
            if not p:IsAvailable() then label = L.PROVIDER_NOT_LOADED:format(label) end
            c:Add(key, label)
        end
        return c:GetData()
    end, L.SETTING_PROVIDER_TIP)
    provider:SetValueChangedCallback(function()
        if ns.Navigator.active then ns.Navigator:Guide(true) end
        ns.UI:Refresh()
    end)

    local autoRecalc = add("autoRecalc", Settings.VarType.Boolean, L.SETTING_AUTORECALC, ns.defaults.autoRecalc)
    Settings.CreateCheckbox(category, autoRecalc, L.SETTING_AUTORECALC_TIP)

    local announce = add("announce", Settings.VarType.Boolean, L.SETTING_ANNOUNCE, ns.defaults.announce)
    Settings.CreateCheckbox(category, announce, L.SETTING_ANNOUNCE_TIP)

    local resume = add("resume", Settings.VarType.Boolean, L.SETTING_RESUME, ns.defaults.resume)
    Settings.CreateCheckbox(category, resume, L.SETTING_RESUME_TIP)

    local scale = add("scale", Settings.VarType.Number, L.SETTING_SCALE, ns.defaults.scale)
    local options = Settings.CreateSliderOptions(0.7, 1.5, 0.05)
    options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(v)
        return ("%d%%"):format(v * 100 + 0.5)
    end)
    Settings.CreateSlider(category, scale, options)
    scale:SetValueChangedCallback(function() ns.UI:ApplyScale() end)

    -- Saved inverted (db.minimap.hide, as minimap-button addons keep it), so a proxy shows "Show".
    local minimapButton = Settings.RegisterProxySetting(category, "CompletionistQ_minimapButton",
        Settings.VarType.Boolean, L.SETTING_MINIMAP, not ns.defaults.minimap.hide,
        function() return ns.MinimapButton:GetVisible() end,
        function(show) ns.MinimapButton:SetVisible(show) end)
    Settings.CreateCheckbox(category, minimapButton, L.SETTING_MINIMAP_TIP)

    Settings.RegisterAddOnCategory(category)
end

ns:On("DB_READY", register)

function ns.OpenSettings()
    if not category then return end
    if InCombatLockdown() then   -- opening the panel is restricted in combat
        ns.Print(L.CONFIG_IN_COMBAT)
        return
    end
    Settings.OpenToCategory(category:GetID())
end
