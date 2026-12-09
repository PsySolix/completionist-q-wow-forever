-- Every WoW client name the addon uses must be listed in tests/verified_api.lua, which
-- tools/verify_api.py writes only after finding each one in Blizzard's own Forever UI
-- source. Adding or misspelling an API call makes this test fail until it is verified:
--
--   git clone --depth 1 --branch forever https://github.com/Gethe/wow-ui-source.git
--   python3 tools/verify_api.py wow-ui-source
local T = require("tests.lib")
local scan = dofile("tests/api_scan.lua")
local manifest = dofile("tests/verified_api.lua")

local KINDS = {
    { "globals", "global" },
    { "members", "table member" },
    { "methods", "widget/object method" },
    { "events", "event" },
    { "templates", "template or font object" },
}

T.describe("Verified client API", function()
    local used = scan.scan("CompletionistQ.toc")

    for _, kind in ipairs(KINDS) do
        local key, label = kind[1], kind[2]
        T.it(("every %s the addon uses was found in Blizzard's source"):format(label), function()
            local missing = {}
            for name in pairs(used[key]) do
                if not manifest[key][name] then missing[#missing + 1] = name end
            end
            table.sort(missing)
            T.eq(#missing, 0, ("not in tests/verified_api.lua (run tools/verify_api.py): %s"):format(table.concat(missing, ", ")))
        end)
    end

    T.it("the manifest names the source it was checked against", function()
        T.truthy(manifest.source:find("forever", 1, true))
    end)

    T.it("the scanner finds a realistic amount (guards against it silently matching nothing)", function()
        local count = 0
        for _, kind in ipairs(KINDS) do for _ in pairs(used[kind[1]]) do count = count + 1 end end
        T.truthy(count > 100, "found " .. count)
    end)
end)
