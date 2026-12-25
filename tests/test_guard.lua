-- Guard.lua: an EasyFind older than the one it names gets one chat line in
-- this extension's own words, and every code file stops before it touches
-- anything. Run: lua tests/test_guard.lua
local ROOT = (arg and arg[0] or ""):match("^(.-)tests[/\\]") or "./"
local TITLE = "EasyFind [Auctionator]"
local WORDS = "Needs EasyFind %s or later: update EasyFind."

local function Read(path)
    local f = assert(io.open(ROOT .. path, "rb"))
    local s = f:read("a"):gsub("\r\n", "\n")
    f:close()
    return s
end

-- The toc's Lua files in load order.
local function TocFiles()
    local out = {}
    for line in Read("EasyFind_Auctionator.toc"):gmatch("[^\n]+") do
        local file = line:match("^%s*([^#%s]%S*%.lua)")
        if file then out[#out + 1] = file end
    end
    return out
end

local function CodeFiles()
    local out = {}
    for _, file in ipairs(TocFiles()) do
        if not (file:find("^Locales/") or file == "Guard.lua") then out[#out + 1] = file end
    end
    return out
end

local function ShippedLocale()
    local own = {}
    assert(loadfile(ROOT .. "Locales/enUS.lua"))("EasyFind_Auctionator", own)
    return own.L
end

local function RunGuard(version, loggedIn, locale)
    local printed, frames = {}, {}
    local env = setmetatable({
        C_AddOns = { GetAddOnMetadata = function(addon, field)
            if addon == "EasyFind" and field == "Version" then return version end
            if field == "Title" then return TITLE end
        end },
        IsLoggedIn = function() return loggedIn end,
        print = function(s) printed[#printed + 1] = s end,
        CreateFrame = function()
            local f = { events = {} }
            function f:Hide() end
            function f:RegisterEvent(e) self.events[e] = true end
            function f:UnregisterAllEvents() self.events = {} end
            function f:SetScript(_, fn) self.onEvent = fn end
            frames[#frames + 1] = f
            return f
        end,
    }, { __index = _G })
    local own = { L = locale }
    assert(loadfile(ROOT .. "Guard.lua", "t", env))("EasyFind_Auctionator", own)
    return own, printed, frames
end

local pass, fail = 0, 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then pass = pass + 1 print("  ok   " .. name) else fail = fail + 1 print("  FAIL " .. name .. "\n       " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

print("== AuctionatorGuard ==")

check("anOlderEasyFind_oneLineNamingTheOldest", function()
    local own, printed = RunGuard("3.4.4", true, ShippedLocale())
    eq(own.tooOld, true, "the files are told to stop")
    eq(#printed, 1, "after login: the line at once")
    eq(printed[1], "|cff66ccff" .. TITLE .. ":|r " .. WORDS:format("4.0.0"), "the addon and the version it needs")
end)

check("beforeLogin_theLineWaitsForIt", function()
    local own, printed, frames = RunGuard("3.4.4", false, ShippedLocale())
    eq(own.tooOld, true)
    eq(#printed, 0, "nothing while the game loads")
    eq(#frames, 1)
    eq(frames[1].events.PLAYER_LOGIN, true, "waiting for the login")
    frames[1].onEvent(frames[1], "PLAYER_LOGIN")
    eq(#printed, 1, "said at the login")
    eq(next(frames[1].events), nil, "and never again")
end)

check("theOldestAndNewer_runAsIs", function()
    for _, v in ipairs({ "4.0.0", "4.0.1", "4.3.0", "5.0.0", "5.16.2", "10.0.0", "@project-version@" }) do
        local own, printed, frames = RunGuard(v, true, ShippedLocale())
        eq(own.tooOld, nil, v)
        eq(#printed, 0, v)
        eq(#frames, 0, v)
    end
    eq(RunGuard(nil, true, ShippedLocale()).tooOld, nil, "a version it cannot read never stops anything")
end)

-- An old EasyFind holds no such key: the words are this extension's.
check("theLine_isThisExtensionsOwnText", function()
    local L = ShippedLocale()
    eq(rawget(L, "EXT_NEEDS_EASYFIND_FMT"), WORDS, "the shipped words")
    rawset(L, "EXT_NEEDS_EASYFIND_FMT", "Braucht EasyFind %s.")
    local _, printed = RunGuard("3.4.4", true, L)
    eq(printed[1], "|cff66ccff" .. TITLE .. ":|r Braucht EasyFind 4.0.0.", "a locale's own words")
    _, printed = RunGuard("3.4.4", true, nil)
    eq(printed[1], "|cff66ccff" .. TITLE .. ":|r " .. WORDS:format("4.0.0"), "no locale table: English")
    -- A missing key reads as its own name in this table: never printed.
    _, printed = RunGuard("3.4.4", true, setmetatable({}, getmetatable(L)))
    eq(printed[1], "|cff66ccff" .. TITLE .. ":|r " .. WORDS:format("4.0.0"), "no such key: English")
end)

check("theOldestIsALineCIReads", function()
    eq(Read("Guard.lua"):find('\nlocal MIN_EASYFIND = "%d+%.%d+%.%d+"\n') ~= nil, true, "ci.yml reads the version from this line")
end)

check("theGuardLoadsAfterTheLocales_beforeEveryCodeFile", function()
    local order = {}
    for i, file in ipairs(TocFiles()) do order[file] = i end
    eq(order["Guard.lua"] ~= nil, true, "listed in the toc")
    for file, i in pairs(order) do
        if file:find("^Locales/") then
            eq(i < order["Guard.lua"], true, file .. " before the guard")
        elseif file ~= "Guard.lua" then
            eq(i > order["Guard.lua"], true, file .. " after the guard")
        end
    end
end)

check("everyCodeFile_stopsBeforeTouchingAnything", function()
    local files = CodeFiles()
    eq(#files >= 3, true, "the code files: " .. #files)
    -- Everything a file needs to go on is there: only the guard stops it.
    local read
    local api = setmetatable({ VERSION = 1 }, { __index = function(_, k) read = read or k end })
    local env = setmetatable({
        EasyFind = { API = api },
        C_AddOns = { IsAddOnLoaded = function() return true end },
    }, { __index = _G })
    local L = ShippedLocale()
    local own = { tooOld = true, L = L, KEY = "auctionator" }
    for _, file in ipairs(files) do
        local ok, err = pcall(assert(loadfile(ROOT .. file, "t", env)), "EasyFind_Auctionator", own)
        eq(ok, true, file .. ": " .. tostring(err))
        eq(read, nil, file .. " read EasyFind's API")
    end
    for k in pairs(own) do eq(k == "tooOld" or k == "L" or k == "KEY", true, "set on the stopped extension: " .. tostring(k)) end
    eq(rawequal(own.L, L), true)
end)

print(("%d passed, %d failed"):format(pass, fail))
if fail > 0 then os.exit(1) end
