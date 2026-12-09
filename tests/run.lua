-- Run from the repository root:  lua5.1 tests/run.lua   (or: python3 tools/run_tests.py)
package.path = "./?.lua;" .. package.path

local T = require("tests.lib")
local W = require("tests.wowmock")

-- An error inside an event handler is isolated and sent to the error handler. In the game that
-- shows a popup; here it must fail the test, unless the test declared it expects errors.
T.afterEach = function()
    local errors = W.errors
    if #errors > 0 and not W.swallowErrors then
        local first = errors[1]
        W.errors = {}
        error("unreported error in an event handler: " .. tostring(first), 0)
    end
end
dofile("tests/test_routeplanner.lua")
dofile("tests/test_flow.lua")
dofile("tests/test_ui_smoke.lua")
dofile("tests/test_api_manifest.lua")
dofile("tests/test_toc.lua")

if not T.report() then os.exit(1) end
