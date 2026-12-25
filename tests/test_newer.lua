-- Newer.lua: parts held back by the EasyFind installed are said in one chat
-- line, once, 8 seconds after a login, for every extension together; never
-- after a reload. And Crafts.lua asks for it only where EasyFind alone
-- holds @profit back. Run: lua tests/test_newer.lua
local ROOT = (arg and arg[0] or ""):match("^(.-)tests[/\\]") or "./"
local ADDON, TITLE = "EasyFind_Auctionator", "EasyFind [Auctionator]"
local WORDS = "Update EasyFind to %s or later for the newest features of %s."
local PREFIX = "|cff66ccffEasyFind:|r "

local function ShippedLocale()
    local own = {}
    assert(loadfile(ROOT .. "Locales/enUS.lua"))(ADDON, own)
    return own.L
end

-- A client of its own: its clock, timers, frames, chat and the shared global.
local function World(loggedIn)
    local w = { now = 100, timers = {}, frames = {}, printed = {}, titles = {} }
    w.env = setmetatable({
        IsLoggedIn = function() return loggedIn end,
        GetTime = function() return w.now end,
        C_Timer = { After = function(delay, fn) w.timers[#w.timers + 1] = { at = w.now + delay, delay = delay, fn = fn } end },
        C_AddOns = { GetAddOnMetadata = function(addon, field) return field == "Title" and w.titles[addon] or nil end },
        CreateFrame = function()
            local f = { events = {} }
            function f:RegisterEvent(e) self.events[e] = true end
            function f:UnregisterAllEvents() self.events = {} end
            function f:SetScript(_, fn) self.onEvent = fn end
            w.frames[#w.frames + 1] = f
            return f
        end,
        print = function(s) w.printed[#w.printed + 1] = s end,
    }, { __index = _G })
    -- One extension's copy of the file.
    function w.Load(addon, title, own)
        w.titles[addon] = title
        own = own or { L = ShippedLocale() }
        assert(loadfile(ROOT .. "Newer.lua", "t", w.env))(addon, own)
        return own
    end
    -- Time passes: the timers due by then run.
    function w.Wait(seconds)
        w.now = w.now + seconds
        local i = 1
        while i <= #w.timers do
            if w.timers[i].at <= w.now then table.remove(w.timers, i).fn() else i = i + 1 end
        end
    end
    function w.EnterWorld(initialLogin)
        for _, f in ipairs(w.frames) do
            if f.events.PLAYER_ENTERING_WORLD then f.onEvent(f, "PLAYER_ENTERING_WORLD", initialLogin, not initialLogin) end
        end
    end
    function w.Listening()
        for _, f in ipairs(w.frames) do
            if next(f.events) ~= nil then return true end
        end
        return false
    end
    return w
end

-- Crafts.lua at its start, on an EasyFind and a client as given; what it asked for.
local function StartCrafts(world)
    local asked, decorators = {}, {}
    local api = { VERSION = 1, MINOR = world.minor }
    if world.decorators ~= false then api.RegisterRowDecorator = function(def) decorators[#decorators + 1] = def.id end end
    local env = setmetatable({
        EasyFind = { API = api },
        C_AddOns = { IsAddOnLoaded = function(name) return world.auctionator ~= false and name == "Auctionator" end },
        C_TradeSkillUI = world.tradeSkill,
    }, { __index = _G })
    local db = { craftCost = world.craftCost }
    local own = { KEY = "auctionator", L = ShippedLocale(), DB = function() return db end,
                  NeedsNewer = function(version) asked[#asked + 1] = version end }
    assert(loadfile(ROOT .. "Crafts.lua", "t", env))(ADDON, own)
    -- As Prices.lua starts it at the login.
    if own.Crafts then own.Crafts.Start() end
    return asked, decorators, own
end
local SCHEMATICS = { GetRecipeSchematic = function() end }

local pass, fail = 0, 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then pass = pass + 1 print("  ok   " .. name) else fail = fail + 1 print("  FAIL " .. name .. "\n       " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

print("== AuctionatorNewer ==")

check("loadedAndNeverCalled_noLine_whateverTheEventSays", function()
    for _, initialLogin in ipairs({ true, false }) do
        local w = World(false)
        w.Load(ADDON, TITLE)
        w.EnterWorld(initialLogin)
        w.Wait(60)
        eq(#w.printed, 0, "no line")
        eq(#w.timers, 0, "no timer")
    end
end)

check("calledBeforeTheLogin_oneLineEightSecondsAfterIt", function()
    local w = World(false)
    local own = w.Load(ADDON, TITLE)
    own.NeedsNewer("5.17.0")
    eq(#w.timers, 0, "no login yet: nothing set going")
    w.EnterWorld(true)
    eq(#w.timers, 1)
    eq(w.timers[1].delay, 8, "8 seconds after the login")
    eq(w.Listening(), false, "the frame listens to nothing afterwards")
    w.Wait(7.9)
    eq(#w.printed, 0, "not before")
    w.Wait(0.1)
    eq(#w.printed, 1, "exactly one line")
    eq(w.printed[1], PREFIX .. WORDS:format("5.17.0", TITLE), "the version and the addon's title")
    w.Wait(600)
    eq(#w.printed, 1, "never again")
end)

check("aReload_calledBeforeOrAfter_noLine", function()
    local w = World(false)
    local own = w.Load(ADDON, TITLE)
    own.NeedsNewer("5.17.0")
    w.EnterWorld(false)
    eq(#w.timers, 0, "called before: no timer")
    w.Wait(60)
    eq(#w.printed, 0)
    eq(w.Listening(), false)

    w = World(false)
    own = w.Load(ADDON, TITLE)
    w.EnterWorld(false)
    own.NeedsNewer("5.17.0")
    eq(#w.timers, 0, "called after: no timer")
    w.Wait(60)
    eq(#w.printed, 0)
end)

check("theLoginFirst_theCallTwentySecondsLater_theLineAtOnce", function()
    local w = World(false)
    local own = w.Load(ADDON, TITLE)
    w.EnterWorld(true)
    w.Wait(20)
    eq(#w.timers, 0, "nothing asked yet")
    own.NeedsNewer("5.17.0")
    eq(#w.timers, 1)
    eq(w.timers[1].delay, 0, "a timer of 0")
    w.Wait(0)
    eq(#w.printed, 1)
    eq(w.printed[1], PREFIX .. WORDS:format("5.17.0", TITLE))
end)

check("aCallAfterTheLine_nothingMore", function()
    local w = World(false)
    local own = w.Load(ADDON, TITLE)
    own.NeedsNewer("5.17.0")
    w.EnterWorld(true)
    w.Wait(8)
    eq(#w.printed, 1)
    own.NeedsNewer("5.18.0")
    eq(#w.timers, 0, "no timer")
    w.Wait(60)
    eq(#w.printed, 1, "no second line")
end)

check("twoExtensions_oneFrameOneLine_bothTitles_theHigherVersion", function()
    for _, versions in ipairs({ { "5.9.0", "5.17.0" }, { "5.17.0", "5.9.0" } }) do
        local w = World(false)
        local a = w.Load(ADDON, TITLE)
        local b = w.Load("EasyFind_Notes", "EasyFind [Notes]", {})
        eq(#w.frames, 1, "one frame for both")
        a.NeedsNewer(versions[1])
        b.NeedsNewer(versions[2])
        w.EnterWorld(true)
        w.Wait(8)
        eq(#w.printed, 1, "one line")
        eq(w.printed[1], PREFIX .. WORDS:format("5.17.0", TITLE .. ", EasyFind [Notes]"), "both titles, the higher version")
    end
end)

check("twoExtensions_theSecondAskingAfterTheLine_theFirstTitleAlone", function()
    local w = World(false)
    local a = w.Load(ADDON, TITLE)
    local b = w.Load("EasyFind_Notes", "EasyFind [Notes]", {})
    a.NeedsNewer("5.17.0")
    w.EnterWorld(true)
    w.Wait(8)
    eq(w.printed[1], PREFIX .. WORDS:format("5.17.0", TITLE), "the first title alone")
    b.NeedsNewer("5.18.0")
    w.Wait(60)
    eq(#w.printed, 1, "no second line")
    eq(#w.timers, 0)
end)

check("theSameExtensionCallingTwice_itsTitleOnce", function()
    local w = World(false)
    local own = w.Load(ADDON, TITLE)
    own.NeedsNewer("5.17.0")
    own.NeedsNewer("5.17.0")
    w.EnterWorld(true)
    w.Wait(8)
    eq(#w.printed, 1)
    eq(w.printed[1], PREFIX .. WORDS:format("5.17.0", TITLE), "named once")
end)

check("loadedAlreadyLoggedIn_noFrame_noLineOnAnyCall", function()
    local w = World(true)
    local own = w.Load(ADDON, TITLE)
    eq(#w.frames, 0, "no frame")
    own.NeedsNewer("5.17.0")
    eq(#w.timers, 0, "no timer")
    w.Wait(60)
    own.NeedsNewer("5.18.0")
    w.Wait(60)
    eq(#w.printed, 0, "silent")
end)

check("aStoppedExtension_definesNothing_makesNoGlobal", function()
    local w = World(false)
    local own = w.Load(ADDON, TITLE, { tooOld = true, L = ShippedLocale() })
    eq(own.NeedsNewer, nil, "nothing defined")
    eq(rawget(w.env, "EasyFindNewerNeeded"), nil, "no global")
    eq(#w.frames, 0, "no frame")
end)

check("theLine_isThisExtensionsOwnText", function()
    local L = ShippedLocale()
    eq(rawget(L, "NEWER_EASYFIND_FMT"), WORDS, "the shipped words")
    rawset(L, "NEWER_EASYFIND_FMT", "EasyFind %s: %s.")
    local w = World(false)
    w.Load(ADDON, TITLE, { L = L }).NeedsNewer("5.17.0")
    w.EnterWorld(true)
    w.Wait(8)
    eq(w.printed[1], PREFIX .. "EasyFind 5.17.0: " .. TITLE .. ".", "a locale's own words")
    w = World(false)
    w.Load(ADDON, TITLE, {}).NeedsNewer("5.17.0")
    w.EnterWorld(true)
    w.Wait(8)
    eq(w.printed[1], PREFIX .. WORDS:format("5.17.0", TITLE), "no locale table: English")
end)

check("theFileLoadsRightAfterTheGuard", function()
    local f = assert(io.open(ROOT .. "EasyFind_Auctionator.toc", "rb"))
    local toc = f:read("a"):gsub("\r\n", "\n")
    f:close()
    eq(toc:find("\nGuard.lua\nNewer.lua\n", 1, true) ~= nil, true, "the toc's order")
end)

check("crafts_easyFindAloneHoldingProfitBack_asksOnce", function()
    local asked, decorators = StartCrafts({ minor = 20, tradeSkill = SCHEMATICS })
    eq(#asked, 1, "API MINOR 20: one call")
    eq(asked[1], "5.17.0", "the release that has @profit")
    eq(table.concat(decorators, " "), "auctionatorCraft", "craft cost runs as it is")
    asked, decorators = StartCrafts({ minor = 0, decorators = false, tradeSkill = SCHEMATICS })
    eq(#asked, 1, "an EasyFind without row decorators: one call")
    eq(#decorators, 0)
end)

check("crafts_anEasyFindThatHasProfit_asksNothing", function()
    for _, minor in ipairs({ 21, 22 }) do
        local asked, decorators = StartCrafts({ minor = minor, tradeSkill = SCHEMATICS })
        eq(#asked, 0, "API MINOR " .. minor)
        eq(table.concat(decorators, " "), "auctionatorCraft profit")
    end
end)

check("crafts_theClientTheHostOrTheSwitchHoldingItBack_asksNothing", function()
    eq(#StartCrafts({ minor = 20, tradeSkill = nil }), 0, "a client without the recipe API")
    eq(#StartCrafts({ minor = 20, tradeSkill = {} }), 0, "a client without recipe schematics")
    local asked, _, own = StartCrafts({ minor = 20, tradeSkill = SCHEMATICS, auctionator = false })
    eq(#asked, 0, "Auctionator not loaded")
    eq(own.Crafts, nil, "nothing to start")
    eq(#StartCrafts({ minor = 20, tradeSkill = SCHEMATICS, craftCost = false }), 0, "craft cost switched off")
end)

print(("%d passed, %d failed"):format(pass, fail))
if fail > 0 then os.exit(1) end
