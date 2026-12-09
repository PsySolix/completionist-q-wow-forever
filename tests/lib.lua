-- Minimal test harness (Lua 5.1). No dependencies.
local T = { passed = 0, failed = 0, failures = {} }

local currentSuite = ""

function T.describe(name, fn)
    currentSuite = name
    fn()
end

-- Optional hook run after each test body (tests/run.lua uses it to fail on unreported handler errors).
T.afterEach = nil

function T.it(name, fn)
    local ok, err = pcall(fn)
    if ok and T.afterEach then ok, err = pcall(T.afterEach) end
    if ok then
        T.passed = T.passed + 1
    else
        T.failed = T.failed + 1
        T.failures[#T.failures + 1] = currentSuite .. " > " .. name .. "\n    " .. tostring(err)
    end
end

local function fmt(v)
    if type(v) == "string" then return ("%q"):format(v) end
    return tostring(v)
end

function T.eq(actual, expected, msg)
    if actual ~= expected then
        error((msg and (msg .. ": ") or "") .. "expected " .. fmt(expected) .. ", got " .. fmt(actual), 2)
    end
end

function T.truthy(v, msg)
    if not v then error(msg or "expected truthy value", 2) end
end

function T.near(actual, expected, tol, msg)
    tol = tol or 1e-6
    if type(actual) ~= "number" or math.abs(actual - expected) > tol then
        error((msg and (msg .. ": ") or "") .. "expected ~" .. fmt(expected) .. ", got " .. fmt(actual), 2)
    end
end

function T.same(actual, expected, msg)
    local function ser(t)
        if type(t) ~= "table" then return fmt(t) end
        local parts = {}
        for i = 1, #t do parts[i] = ser(t[i]) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    local a, e = ser(actual), ser(expected)
    if a ~= e then error((msg and (msg .. ": ") or "") .. "expected " .. e .. ", got " .. a, 2) end
end

function T.report()
    for _, f in ipairs(T.failures) do print("FAIL " .. f) end
    print(("%d passed, %d failed"):format(T.passed, T.failed))
    return T.failed == 0
end

return T
