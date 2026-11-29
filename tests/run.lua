-- Run from the repository root:  lua5.1 tests/run.lua   (or: python3 tools/run_tests.py)
package.path = "./?.lua;" .. package.path

local T = require("tests.lib")
dofile("tests/test_routeplanner.lua")
dofile("tests/test_flow.lua")
dofile("tests/test_ui_smoke.lua")
dofile("tests/test_api_manifest.lua")

if not T.report() then os.exit(1) end
