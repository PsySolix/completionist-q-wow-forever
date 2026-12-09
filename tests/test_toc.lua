-- The TOC is what the game loads. Every file it lists must exist, and every addon .lua
-- file must be listed, or the game would silently miss a module that the tests (which
-- load from the TOC too) exercise.
local T = require("tests.lib")
local scan = dofile("tests/api_scan.lua")

T.describe("TOC", function()
    local listed = scan.tocFiles("CompletionistQ.toc")

    T.it("lists only files that exist, once each", function()
        local seen = {}
        for _, path in ipairs(listed) do
            local f = io.open(path, "r")
            T.truthy(f, path .. " is listed but missing")
            if f then f:close() end
            T.truthy(not seen[path], path .. " is listed twice")
            seen[path] = true
        end
        T.truthy(#listed > 10, "found the TOC's files")
    end)

    T.it("lists every addon .lua file", function()
        -- tools/run_tests.py (lupa has no io.popen) passes the files on disk in; real Lua asks `find`.
        -- Hidden folders are skipped: CI installs Lua into ./.lua, which is not part of the addon.
        local onDisk = rawget(_G, "ADDON_LUA_FILES")
        if not onDisk then
            local ok, p = pcall(io.popen,
                'find . -type f -name "*.lua" -not -path "./.*" -not -path "./tests/*" -not -path "./tools/*" 2>/dev/null')
            if not ok or not p then return end   -- neither is available here: skip
            onDisk = {}
            for line in p:lines() do onDisk[#onDisk + 1] = (line:gsub("^%./", "")) end
            p:close()
        end
        local inToc = {}
        for _, path in ipairs(listed) do inToc[path] = true end
        local unlisted = {}
        for _, path in ipairs(onDisk) do
            if not inToc[path] then unlisted[#unlisted + 1] = path end
        end
        table.sort(unlisted)
        T.eq(#unlisted, 0, "not in CompletionistQ.toc: " .. table.concat(unlisted, ", "))
        T.truthy(#onDisk >= #listed, "saw the addon's files on disk")
    end)

    T.it("loads locales and core before everything that uses them", function()
        T.eq(listed[1], "Locales/enUS.lua")
        T.eq(listed[2], "Core/Init.lua")
    end)
end)
