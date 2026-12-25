-- The toc's files on EasyFind's own API file (EASYFIND_ROOT, else an EasyFind
-- checkout beside this one): what they call without asking is in it, and
-- they load, register and log in on it without an error. CI runs this on
-- EasyFind's newest and on the oldest Guard.lua names.
-- Run: lua tests/test_api.lua
local ROOT = (arg and arg[0] or ""):match("^(.-)tests[/\\]") or "./"
local EF = (os.getenv("EASYFIND_ROOT") or (ROOT .. "../EasyFind")):gsub("[/\\]+$", "") .. "/"

local function Read(path)
    local f = assert(io.open(path, "rb"), "cannot read " .. path)
    local s = f:read("a"):gsub("\r\n", "\n")
    f:close()
    return s
end

local function TocFiles()
    local out = {}
    for line in Read(ROOT .. "EasyFind_Auctionator.toc"):gmatch("[^\n]+") do
        local file = line:match("^%s*([^#%s]%S*%.lua)")
        if file then out[#out + 1] = file end
    end
    return out
end

-- EasyFind: its API file alone, the rest of the addon as empty places.
local function Nothing() end
local errors, dialog = {}, nil
function geterrorhandler() return function(err) errors[#errors + 1] = tostring(err) end end
local core = {
    L = setmetatable({}, { __index = function(_, k) return k end }),
    -- No frame pump here: delayed and sliced work runs at once.
    Utils = { slower = string.lower, sfind = string.find, SafeAfter = function(_, fn) fn() end,
              Unsliced = function(fn, ...) return fn(...) end, SliceCheckpoint = Nothing, SliceYield = Nothing },
    CategoryMap = { Add = Nothing, AddGroup = Nothing, ProviderCategory = {}, CoreCategory = {} },
    SearchEngine = { AddProvider = Nothing },
    Database = { AddDynamicProvider = Nothing },
    Filters = { AddExtensionFilter = Nothing, AddQuickFilter = Nothing },
    RequestNotes = function() return false end,
    ShowThemedDialog = function(opts) dialog = opts end,
}
EasyFind = {}
assert(loadfile(EF .. "Core/API.lua"))("EasyFind", core)
local API = EasyFind.API
local VERSION = Read(EF .. "EasyFind.toc"):match("## Version:%s*(%S+)")

-- Auctionator: one list, terms as "name;quantity".
local lists, order = { Mats = { "Linen Cloth;20" } }, { "Mats" }
local function Copy(t) local o = {} for i = 1, #t do o[i] = t[i] end return o end
Auctionator = {
    API = { v1 = {
        GetAuctionPriceByItemID = function() return 125 end,
        GetAuctionPriceByItemLink = function() return 125 end,
        GetShoppingListItems = function(_, name) return Copy(lists[name]) end,
        CreateShoppingList = function(_, name, items)
            if not lists[name] then order[#order + 1] = name end
            lists[name] = Copy(items)
        end,
        DeleteShoppingListItem = Nothing,
        ConvertToSearchString = function(_, term) return term.searchString .. ";" .. (term.quantity or "") end,
        ConvertFromSearchString = function(_, raw)
            local name, qty = raw:match("^(.-);(.*)$")
            return { searchString = name, quantity = tonumber(qty) }
        end,
        MultiSearchAdvanced = Nothing,
    } },
    Shopping = { ListManager = {
        GetCount = function() return #order end,
        GetByIndex = function(_, i)
            local name = order[i]
            return { GetName = function() return name end }
        end,
        GetIndexForName = function(_, name)
            for i = 1, #order do if order[i] == name then return i end end
        end,
    } },
}

-- The client: recipe schematics too, so every registration is reached.
C_AddOns = {
    IsAddOnLoaded = function(name) return name == "Auctionator" end,
    DoesAddOnExist = function() return true end,
    GetAddOnMetadata = function(addon, field)
        if addon == "EasyFind" and field == "Version" then return VERSION end
        if field == "Title" then return "EasyFind [Auctionator]" end
        if field == "X-Curse-Project-ID" then return "1782460" end
    end,
}
C_TradeSkillUI = { GetRecipeSchematic = Nothing }
C_Item = {
    GetItemInfoInstant = function(name) return name == "Linen Cloth" and 2589 or nil end,
    GetItemInfo = function(id) return "Linen Cloth", "item:" .. id end,
    GetItemNameByID = function() return "Linen Cloth" end,
}
C_Timer = { After = function(_, fn) fn() end }
local frames = {}
function CreateFrame()
    local f = { events = {} }
    function f:Hide() end
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    function f:UnregisterAllEvents() self.events = {} end
    function f:SetScript(_, fn) self.onEvent = fn end
    frames[#frames + 1] = f
    return f
end
function IsLoggedIn() return false end
function IsShiftKeyDown() return false end
function InCombatLockdown() return false end
function strtrim(str) return (str:gsub("^%s+", ""):gsub("%s+$", "")) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
local printed = {}
local realPrint = print
print = function(s) printed[#printed + 1] = tostring(s) end

-- The provider as the files hand it over, passed on to EasyFind as it is.
local provider
local RegisterSearchProvider = API.RegisterSearchProvider
API.RegisterSearchProvider = function(def)
    provider = def
    return RegisterSearchProvider(def)
end

local own, loadError = {}, nil
for _, file in ipairs(TocFiles()) do
    local ok, err = pcall(assert(loadfile(ROOT .. file)), "EasyFind_Auctionator", own)
    if not ok then loadError = loadError or (file .. ": " .. tostring(err)) end
end
for i = 1, #frames do
    local f = frames[i]
    if f.events.PLAYER_LOGIN then
        local ok, err = pcall(f.onEvent, f, "PLAYER_LOGIN")
        if not ok then loadError = loadError or ("at login: " .. tostring(err)) end
    end
end
print = realPrint

local pass, fail = 0, 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then pass = pass + 1 print("  ok   " .. name) else fail = fail + 1 print("  FAIL " .. name .. "\n       " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

print(("== AuctionatorOnEasyFind %s (API %s.%s) =="):format(tostring(VERSION), tostring(API.VERSION), tostring(API.MINOR)))

check("thisEasyFind_isNotTooOld", function()
    eq(own.tooOld, nil, "EasyFind " .. tostring(VERSION) .. " is one the guard lets through")
end)

-- A name a file reads without calling it is one it asks for first.
check("whatTheFilesCallWithoutAsking_isInThisEasyFind", function()
    local unasked = {}
    for _, file in ipairs(TocFiles()) do
        local src = "\n" .. Read(ROOT .. file)
        local asked = {}
        for name, after in src:gmatch("[^%w_%.]API%.([%a_][%w_]*)%s*([^%s])") do
            if after ~= "(" then asked[name] = true end
        end
        for name in src:gmatch("[^%w_%.]API%.([%a_][%w_]*)%s*%(") do
            if not asked[name] then
                unasked[name] = true
                eq(type(API[name]), "function", file .. " calls API." .. name .. " without asking for it")
            end
        end
    end
    eq(unasked.RegisterExtension, true, "the calls were found")
    eq(unasked.RegisterSearchProvider, true)
end)

check("theFilesLoadRegisterAndLogIn_withoutAnError", function()
    eq(loadError, nil, "a file or the login")
    eq(errors[1], nil, "an error EasyFind caught")
    eq(API.IsExtensionRegistered("auctionator"), true, "the extension")
    eq(provider and provider.key, "auctionator", "its rows")
    eq(own.ListsReady(), true, "the lists bound")
    for i = 1, #printed do eq(printed[i], nil, "nothing said in chat") end
end)

check("theRowsAndTheirClicks_runOnIt", function()
    local rows = provider.rows()
    eq(rows[1].isCreate, true, "the create row")
    eq(rows[2].name, "Mats")
    eq(rows[3].name, "Linen Cloth")
    -- A list away from the house: its note where Notes is there, else its scope.
    provider.select(rows[2])
    -- Find the item: EasyFind's search opened on its name.
    for _, entry in ipairs(provider.menu(rows[3])) do
        if entry.onClick and entry.label ~= "Remove from Mats" then entry.onClick() end
    end
    -- The create row asks a name in EasyFind's dialog and makes the list.
    provider.select(rows[1])
    eq(type(dialog), "table", "EasyFind's dialog asked")
    dialog.onAccept("Herbs")
    eq(lists.Herbs ~= nil, true, "the list made")
    own.RefreshLists()
    eq(errors[1], nil, "an error EasyFind caught")
end)

-- @profit needs API MINOR 21: a newer EasyFind is asked for below it alone.
check("aNewerEasyFind_isAskedForOnlyWhereThisOneLacksProfit", function()
    local older = (API.MINOR or 0) < 21
    local need = EasyFindNewerNeeded
    eq(#need.names, older and 1 or 0, "on API MINOR " .. tostring(API.MINOR))
    eq(need.version, older and "5.17.0" or nil)
end)

print(("%d passed, %d failed"):format(pass, fail))
if fail > 0 then os.exit(1) end
