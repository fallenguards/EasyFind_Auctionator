-- Auctionator's prices on EasyFind's item rows and Notes' shopping lists,
-- "Add to shopping list" in the row's menu, a list line's auction search.
-- Auctionator is read through its public API; its data is never copied.
local ADDON, ns = ...
local API = EasyFind and EasyFind.API
if ns.tooOld or not (API and API.VERSION == 1) then return end

local L = ns.L
-- Loaded beside Auctionator (OptionalDeps), nothing without it.
local IsAddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
if not (IsAddOnLoaded and IsAddOnLoaded("Auctionator")) then return end
local KEY = "auctionator"
local ICON = "Interface\\AddOns\\EasyFind_Auctionator\\tag"
local COIN_ICON = "Interface\\Icons\\INV_Misc_Coin_01"
ns.KEY = KEY

local C_Item = C_Item
local sformat = string.format
local GetCoinTextureString = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString or GetCoinTextureString

-- Auctionator's price functions, bound at login; nil until then.
local A = {}

local function DB()
    EasyFindAuctionatorDB = EasyFindAuctionatorDB or {}
    return EasyFindAuctionatorDB
end
ns.DB = DB

-- An on-unless-false switch: nil when on, so the saved table stays small.
function ns.SetSwitch(key, on)
    if on then DB()[key] = nil else DB()[key] = false end
end

function ns.Print(text)
    print(sformat("|cff66ccff%s:|r %s", L["EXT_NAME"], text))
end

function ns.Coins(copper)
    if GetCoinTextureString then return GetCoinTextureString(copper) end
    return tostring(copper)
end

-- The house's own window in sight: another addon's auction window can shrink
-- it away while shown (TSM on retail scales it to 0.001).
local function Seen(frame)
    return frame ~= nil and frame:IsShown() and frame:GetScale() > 0.01
end

function ns.AtAuctionHouse()
    return Seen(AuctionHouseFrame) or Seen(AuctionFrame)
end

-- ==== Auctionator ============================================================

local NEED = { byLink = "GetAuctionPriceByItemLink", byID = "GetAuctionPriceByItemID" }

local function Bind()
    local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
    if not v1 then return false end
    for k, name in pairs(NEED) do
        if type(v1[name]) ~= "function" then return false end
        A[k] = v1[name]
    end
    -- The scan callback is a per-flavor file: present on the modern AH.
    if type(v1.RegisterForDBUpdate) == "function" then A.onUpdate = v1.RegisterForDBUpdate end
    if type(v1.GetAuctionAgeByItemID) == "function" then A.ageByID = v1.GetAuctionAgeByItemID end
    if type(v1.GetAuctionAgeByItemLink) == "function" then A.ageByLink = v1.GetAuctionAgeByItemLink end
    if type(v1.GetDisenchantPriceByItemID) == "function" then A.deByID = v1.GetDisenchantPriceByItemID end
    if type(v1.GetDisenchantPriceByItemLink) == "function" then A.deByLink = v1.GetDisenchantPriceByItemLink end
    if type(v1.GetVendorPriceByItemID) == "function" then A.vendorByID = v1.GetVendorPriceByItemID end
    return true
end

-- The last scanned price in copper: by the link when there is one (gear
-- is keyed by item level), else by the id; nil when never scanned.
function ns.AuctionPrice(link, itemID)
    if link and A.byLink then return A.byLink(ADDON, link) end
    if itemID and A.byID then return A.byID(ADDON, itemID) end
    return nil
end

-- What a merchant asks for the item, as Auctionator saw it at one.
function ns.VendorPrice(itemID)
    return A.vendorByID and A.vendorByID(ADDON, itemID) or nil
end

-- What disenchanting the item brings at the auction house, for EasyFind's
-- net worth; nil for an item that does not disenchant.
local function DisenchantPrice(link, itemID)
    if link and A.deByLink then return A.deByLink(ADDON, link) end
    if itemID and A.deByID then return A.deByID(ADDON, itemID) end
    return nil
end

-- How old the price is, for a shopping list line's hover; keyed as the price.
local function AgeNote(link, itemID)
    local days
    if link and A.ageByLink then days = A.ageByLink(ADDON, link)
    elseif itemID and A.ageByID then days = A.ageByID(ADDON, itemID) end
    if not days then return nil end
    if days == 0 then return L["PRICE_AGE_TODAY"] end
    if days == 1 then return L["PRICE_AGE_ONE"] end
    return sformat(L["PRICE_AGE_FMT"], days)
end

-- ==== EasyFind's item rows ===================================================

-- A row for one random suffix carries its link: that suffix's price, not
-- the cheapest of the item's.
local function RowPrice(row, link)
    if DB().rowPrices == false then return nil end
    return ns.AuctionPrice(row.itemLink or link, row.itemID)
end

-- The client's own name for the row's item, as the list term.
local function RowItemName(row)
    local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(row.itemID)
    return name or row.name
end

local function RowMenu(row)
    if not ns.ListsReady() then return nil end
    local name = RowItemName(row)
    local rows = {}
    if not API.RegisterAddTarget then
        rows[1] = { kind = "menu", label = L["MENU_ADD"], rows = function() return ns.AddToListRows(name) end }
    end
    if ns.AtAuctionHouse() then
        rows[#rows + 1] = { kind = "action", label = L["MENU_SEARCH"],
                            onClick = function()
                                ns.SearchTerms({ ns.TermOf and ns.TermOf(row) or { searchString = name, isExact = true } })
                            end }
    end
    return rows
end

-- ==== an item's sources page =================================================

-- The auction house as a place to get the item: the last scanned price.
local function SourceRows(itemID)
    local price = ns.AuctionPrice(nil, itemID)
    if not price then return nil end
    return { { name = sformat(L["SOURCE_PRICE_FMT"], ns.Coins(price)), note = AgeNote(nil, itemID), icon = COIN_ICON } }
end

local function RefreshRows()
    if ns.Crafts then ns.Crafts.Forget() end
    if API.RefreshRowDecorations then API.RefreshRowDecorations() end
    if API.RefreshPrices then API.RefreshPrices(KEY) end
end

-- A scan reports prices in batches: shown rows repaint once it pauses.
local pending = false
local function OnPricesChanged()
    if pending then return end
    pending = true
    C_Timer.After(0.5, function()
        pending = false
        RefreshRows()
    end)
end

API.RegisterExtension({
    id = KEY,
    name = L["EXT_NAME"],
    description = L["EXT_DESC"],
    icon = ICON,
    keywords = { "auction", "auction house", "prices", "shopping list" },
    scope = KEY,
    settings = function(page, kit)
        local below = kit.Title(page, L["EXT_NAME"], L["SETTINGS_HINT"])
        local x, y = -8, -8   -- the first label under the title's first letter
        -- Another price extension on: whose price the rows show (EasyFind 5.17.0).
        local pick = kit.RowPriceFrom and kit.RowPriceFrom(page)
        if pick then
            pick:SetPoint("TOPLEFT", below, "BOTTOMLEFT", x, y)
            below, x, y = pick, 0, -4
        end
        local box = kit.Checkbox(page, L["OPT_ROW_PRICE"],
            function() return DB().rowPrices ~= false end,
            function(on)
                ns.SetSwitch("rowPrices", on)
                RefreshRows()
            end, L["OPT_ROW_PRICE_TIP"])
        box:SetPoint("TOPLEFT", below, "BOTTOMLEFT", x, y)
        local whole = kit.Checkbox(page, L["OPT_LIST_SEARCH"],
            function() return DB().listSearch ~= false end,
            function(on)
                ns.SetSwitch("listSearch", on)
                if API.RefreshListActions then API.RefreshListActions() end
            end, L["OPT_LIST_SEARCH_TIP"])
        whole:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -4)
        local craft = kit.Checkbox(page, L["OPT_CRAFT_COST"],
            function() return DB().craftCost ~= false end,
            function(on)
                ns.SetSwitch("craftCost", on)
                RefreshRows()
            end)
        craft:SetPoint("TOPLEFT", whole, "BOTTOMLEFT", 0, -4)
    end,
    resetSettings = function()
        local db = DB()
        db.rowPrices, db.listSearch, db.craftCost = nil, nil, nil
        RefreshRows()
        if API.RefreshListActions then API.RefreshListActions() end
    end,
})

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        self:UnregisterEvent("PLAYER_LOGIN")
        if Bind() then
            if API.RegisterRowDecorator then
                API.RegisterRowDecorator({ id = KEY, slot = "price", label = L["DECORATOR_LABEL"], text = RowPrice, menu = RowMenu })
            end
            if API.RegisterPriceSource then
                local kinds = { { key = "auction", label = L["PRICE_KIND"] } }
                if A.deByID or A.deByLink then kinds[2] = { key = "disenchant", label = L["PRICE_DISENCHANT"] } end
                API.RegisterPriceSource(KEY, { label = L["EXT_NAME"], sources = kinds,
                    price = function(kind, itemID, link)
                        if kind == "disenchant" then return DisenchantPrice(link, itemID) end
                        return ns.AuctionPrice(link, itemID), AgeNote(link, itemID)
                    end })
            end
            -- Text lines on the sources page came in MINOR 13.
            if API.RegisterItemSources and (API.MINOR or 0) >= 13 then API.RegisterItemSources(KEY, SourceRows) end
            if A.onUpdate then A.onUpdate(ADDON, OnPricesChanged) end
            if ns.Crafts then ns.Crafts.Start() end
        else
            ns.Print(L["NOT_READY_PRICES"])
        end
        ns.StartLists()
        -- After EasyFind's own login notice (10 s), never beside it.
        C_Timer.After(15, function() if ns.TellNotesMissing then ns.TellNotesMissing() end end)
        -- A list line's Ctrl+click searches in Auctionator's own tab.
        if API.RegisterAuctionSearch then
            API.RegisterAuctionSearch(KEY, function(_, name)
                if not (name and ns.ListsReady() and ns.AtAuctionHouse()) then return false end
                ns.SearchTerms({ { searchString = name, isExact = true } })
                return true
            end)
        end
        self:RegisterEvent("AUCTION_HOUSE_CLOSED")
        self:RegisterEvent("AUCTION_HOUSE_SHOW")
    else
        if event == "AUCTION_HOUSE_CLOSED" then
            -- A last repaint, and the lists it may have changed.
            RefreshRows()
            ns.RefreshLists()
        end
        -- The list button's words follow the house, once its window is up or gone.
        if API.RefreshListActions then C_Timer.After(0, API.RefreshListActions) end
    end
end)
