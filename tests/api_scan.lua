-- Lists what the addon takes from the WoW client, so each name can be checked against
-- Blizzard's own source. One scanner, two users:
--   tools/verify_api.py          looks every name up in the Forever UI source, writes tests/verified_api.lua
--   tests/test_api_manifest.lua  fails when the addon uses a name that manifest does not list
-- The scan is textual and deliberately simple: it may miss exotic spellings, but a name
-- it does report must be verified before it can ship.

local M = {}

-- Lua's string methods (called as ("..."):format(...)) are not client API.
local STRING_METHODS = {
    format = true, lower = true, upper = true, find = true, match = true, gsub = true,
    gmatch = true, sub = true, rep = true, byte = true, len = true, reverse = true,
}
-- Methods of optional third-party addons (called through their own globals).
local EXTERNAL_METHODS = { AddWaypoint = true, RemoveWaypoint = true }
-- Globals that belong to optional addons, not the client.
-- GetMinimapShape is the minimap-shape convention of minimap addons; the client never defines it.
local OPTIONAL_GLOBALS = { ShortestPathForever = true, TomTom = true, GetMinimapShape = true }
-- Methods the addon passes around as values rather than calling (frame.StartMoving).
local METHODS_BY_REFERENCE = { "StartMoving", "StopMovingOrSizing" }
-- Names the addon also defines on its own objects, but calls on client widgets too: never skip them.
local ALWAYS_CHECK = { Show = true, IsShown = true }
-- Client tables whose members the addon reads.
local NAMESPACE_PATTERNS = {
    "C_[%a]+", "Settings", "ScrollUtil", "MenuUtil", "UiMapPoint", "ScrollBoxConstants",
    "SOUNDKIT", "MinimalSliderWithSteppersMixin",
}

local function readFile(path)
    local f = assert(io.open(path, "r"), "cannot open " .. path)
    local text = f:read("*a")
    f:close()
    return text
end

local function stripComments(src)
    return (src:gsub("%-%-[^\n]*", ""))
end

--- The .lua files a TOC lists, in load order.
function M.tocFiles(tocPath)
    local files = {}
    for line in readFile(tocPath):gmatch("[^\r\n]+") do
        local path = line:match("^%s*([^#%s][^%s]*%.lua)%s*$")
        if path then files[#files + 1] = (path:gsub("\\", "/")) end
    end
    return files
end

--- The client globals declared read-only in .luacheckrc (minus optional addons).
local function luacheckGlobals()
    local env = {}
    local chunk = assert(loadfile(".luacheckrc"))
    setfenv(chunk, env)
    chunk()
    local names = {}
    for _, name in ipairs(env.read_globals or {}) do
        if not OPTIONAL_GLOBALS[name] then names[name] = true end
    end
    return names
end

local function add(set, key) set[key] = true end

--- @return table { globals, members, methods, events, templates } each a set of names
function M.scan(tocPath)
    local sources = {}
    for _, path in ipairs(M.tocFiles(tocPath)) do
        sources[#sources + 1] = stripComments(readFile(path))
    end
    local text = table.concat(sources, "\n")

    local used = { globals = luacheckGlobals(), members = {}, methods = {}, events = {}, templates = {} }

    -- Functions the addon defines itself are not client API.
    local own = {}
    for name in text:gmatch("function%s+[%w_%.]+[:%.]([%a_][%w_]*)") do own[name] = true end
    for name in text:gmatch("([%a_][%w_]*)%s*=%s*function") do own[name] = true end

    for name in text:gmatch(":([%a_][%w_]*)%s*%(") do
        if (not own[name] or ALWAYS_CHECK[name]) and not STRING_METHODS[name] and not EXTERNAL_METHODS[name] then
            add(used.methods, name)
        end
    end
    for _, name in ipairs(METHODS_BY_REFERENCE) do
        if text:find("%." .. name .. "%f[^%w_]") then add(used.methods, name) end
    end

    for _, ns in ipairs(NAMESPACE_PATTERNS) do
        local pos = 1
        while true do
            local s, e, name, member = text:find("(" .. ns .. ")%.([%a_][%w_]*)", pos)
            if not s then break end
            local before = s > 1 and text:sub(s - 1, s - 1) or ""
            -- "ns.Settings" or "x.C_Foo" are our own fields, not the client's table.
            if not before:match("[%w_%.:]") then add(used.members, name .. "." .. member) end
            pos = e + 1
        end
    end
    for ns, kind in text:gmatch("Enum%.([%a_]+)%.?([%a_]*)") do
        add(used.members, "Enum." .. ns)
        if kind ~= "" then add(used.members, "Enum." .. ns .. "." .. kind) end
    end

    for event in text:gmatch('RegisterEvent%("([%u_]+)"') do add(used.events, event) end

    for template in text:gmatch('CreateFrame%(%s*"[%w]+"%s*,[^,%(%)\n]-,[^,%(%)\n]-,%s*"([%w_]+)"') do
        add(used.templates, template)
    end
    for template in text:gmatch('CreateFontString%(nil,%s*"%u+",%s*"([%w_]+)"') do add(used.templates, template) end
    for template in text:gmatch('SetFontObject%("([%w_]+)"') do add(used.templates, template) end

    return used
end

return M
