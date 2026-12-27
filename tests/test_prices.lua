-- Prices.lua against a stand-in Auctionator (2026-11-03): at login it
-- offers EasyFind's shopping lists its auction price with the price's age,
-- and searches a list line in its own tab. Run: lua tests/test_prices.lua
local ROOT = (arg and arg[0] or ""):match("^(.-)tests[/\\]") or "./"

local ages, searched, updates = { [2589] = 0, [2592] = 3 }, {}, {}
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(_, id) return id == 2589 and 125 or nil end,
    GetAuctionPriceByItemLink = function(_, link) return link == "item:2592" and 980 or nil end,
    GetAuctionAgeByItemID = function(_, id) return ages[id] end,
    GetAuctionAgeByItemLink = function(_, link) return ages[tonumber(link:match("item:(%d+)"))] end,
    RegisterForDBUpdate = function(_, fn) updates[#updates + 1] = fn end,
    GetDisenchantPriceByItemID = function(_, id) return id == 7005 and 4000 or nil end,
} } }

local sources, searches, refreshed, extension = {}, {}, {}, nil
EasyFind = { API = {
    VERSION = 1,
    MINOR = 13,
    RegisterItemSources = function(id, fn) sources["page:" .. id] = fn end,
    RegisterExtension = function(def) extension = def end,
    RegisterRowDecorator = function(def) sources["decor:" .. def.id] = def end,
    RegisterPriceSource = function(id, def) sources[id] = def end,
    RegisterAuctionSearch = function(id, fn) searches[id] = fn end,
    RefreshPrices = function(id) refreshed[#refreshed + 1] = id end,
} }
C_AddOns = { IsAddOnLoaded = function(name) return name == "Auctionator" end }
C_Item = {}
C_Timer = { After = function(_, fn) fn() end }
local frames = {}
function CreateFrame()
    local f = { events = {} }
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    function f:SetScript(_, fn) self.onEvent = fn end
    frames[#frames + 1] = f
    return f
end

local atHouse, ready = false, true
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }),
             ListsReady = function() return ready end, StartLists = function() end, RefreshLists = function() end,
             SearchTerms = function(terms) searched[#searched + 1] = terms[1].searchString .. (terms[1].isExact and "!" or "") end }
assert(loadfile(ROOT .. "Prices.lua"))("EasyFind_Auctionator", ns)
local HouseInSight = ns.AtAuctionHouse
ns.AtAuctionHouse = function() return atHouse end
frames[1].onEvent(frames[1], "PLAYER_LOGIN")

local pass, fail = 0, 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then pass = pass + 1 print("  ok   " .. name) else fail = fail + 1 print("  FAIL " .. name .. "\n       " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

print("== AuctionatorPrices ==")

check("thePriceSource_oneKind_itsPriceAndAge", function()
    local def = sources.auctionator
    eq(def and def.label, "EXT_NAME", "offered under the extension's name")
    eq(#def.sources, 2, "the auction price, then the disenchant value")
    eq(def.sources[1].key, "auction")
    local copper, note = def.price("auction", 2589, nil)
    eq(copper, 125, "by the id with no link")
    eq(note, "PRICE_AGE_TODAY")
    copper, note = def.price("auction", 2592, "item:2592")
    eq(copper, 980, "by the link when there is one")
    eq(note, "PRICE_AGE_FMT", "days ago")
    copper, note = def.price("auction", 4306, nil)
    eq(copper, nil, "never scanned: no price")
    eq(note, nil)
end)

-- EasyFind's net worth reads the disenchant kind; nil for what does not.
check("thePriceSource_aDisenchantKind", function()
    local def = sources.auctionator
    eq(def.sources[2].key, "disenchant")
    eq(def.price("disenchant", 7005, nil), 4000)
    eq(def.price("disenchant", 2589, nil), nil, "no disenchant: no price")
end)

check("aScan_redrawsTheListsPrices", function()
    refreshed = {}
    updates[1]()
    eq(refreshed[1], "auctionator")
end)

check("theSearch_onlyAtTheHouse_inItsOwnTab", function()
    local fn = searches.auctionator
    eq(fn("item:2589", "Linen Cloth"), false, "away from the house: the house's own box gets it")
    atHouse = true
    eq(fn("item:2589", "Linen Cloth"), true)
    eq(searched[1], "Linen Cloth!", "an exact search for the name")
    ready = false
    eq(fn("item:2589", "Linen Cloth"), false, "lists not bound: not taken")
    ready, atHouse = true, false
end)

-- TSM's window on retail keeps the house's own shown at scale 0.001: not
-- the house to search in (2026-11-03).
check("theHouse_onlyWhenItsWindowIsInSight", function()
    local function Frame(shown, scale)
        return { IsShown = function() return shown end, GetScale = function() return scale end }
    end
    eq(HouseInSight(), false, "no house")
    AuctionHouseFrame = Frame(true, 0.001)
    eq(HouseInSight(), false, "shrunk out of sight behind another window")
    AuctionHouseFrame = Frame(true, 1)
    eq(HouseInSight(), true)
    AuctionHouseFrame, AuctionFrame = nil, Frame(true, 1)
    eq(HouseInSight(), true, "the classic house")
    AuctionFrame = nil
end)

check("theSourcesPage_thePriceAndItsAge_aCoinAtTheRight", function()
    local rows = sources["page:auctionator"](2589, "Linen Cloth")
    eq(#rows, 1, "one line")
    eq(rows[1].name, "SOURCE_PRICE_FMT")
    eq(rows[1].note, "PRICE_AGE_TODAY", "how old")
    eq(rows[1].icon, "Interface\\Icons\\INV_Misc_Coin_01", "a coin at the right")
    eq(sources["page:auctionator"](4306, "Rough Stone"), nil, "never scanned: no section")
end)

check("aRowWithItsOwnLink_thatSuffixsPrice", function()
    local price = sources["decor:auctionator"].text
    eq(price({ itemID = 2592, itemLink = "item:2592" }, "item:2589"), 980, "the row's own link over the base item's")
    eq(price({ itemID = 2589 }, nil), 125, "no link: by the id")
end)

check("resetToDefault_putsThePagesSwitchesBack", function()
    local db = EasyFindAuctionatorDB or {}
    EasyFindAuctionatorDB = db
    db.rowPrices, db.listSearch, db.craftCost, db.kept = false, false, false, "not a setting"
    local before = #refreshed
    extension.resetSettings()
    eq(db.rowPrices, nil, "prices on rows")
    eq(db.listSearch, nil, "the list button")
    eq(db.craftCost, nil, "craft cost")
    eq(db.kept, "not a setting", "what is no setting stays")
    eq(#refreshed > before, true, "the shown rows repaint")
    db.kept = nil
end)

print(("%d passed, %d failed"):format(pass, fail))
if fail > 0 then os.exit(1) end
