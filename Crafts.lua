-- A recipe row's cost at the auction house: its reagents at Auctionator's
-- prices (the vendor's when lower), and what the made item brings after the
-- house's cut. Recipes the game hands reagents for with the profession shut.
local _, ns = ...
local API = EasyFind and EasyFind.API
if ns.tooOld or not (API and API.VERSION == 1) then return end
local IsAddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
if not (IsAddOnLoaded and IsAddOnLoaded("Auctionator")) then return end

local L = ns.L
local TS = C_TradeSkillUI
local sformat = string.format
local CUT = 0.95   -- the auction house keeps 5% of a sale

local Crafts = {}
ns.Crafts = Crafts

local schematics, costs = {}, {}

local function Schematic(recipeID)
    if not (TS and TS.GetRecipeSchematic) then return nil end
    local s = schematics[recipeID]
    if s == nil then
        -- An id the game has no recipe for throws.
        local ok, got = pcall(TS.GetRecipeSchematic, recipeID, false)
        s = ok and type(got) == "table" and got.reagentSlotSchematics and got or false
        schematics[recipeID] = s
    end
    return s or nil
end

-- One reagent's price: the auction's or the vendor's, the lower.
local function UnitPrice(itemID)
    local ah, vendor = ns.AuctionPrice(nil, itemID), ns.VendorPrice and ns.VendorPrice(itemID)
    if ah and vendor then return math.min(ah, vendor) end
    return ah or vendor
end

-- Reagent names the client has not loaded: asked for, and a shown tooltip
-- drawn again once they come.
local asked, waiter, redrawing = {}, nil, false

local function Redraw()
    redrawing = false
    if API.RedrawRowTooltip then API.RedrawRowTooltip() end
end

local function NameLoaded(_, _, itemID)
    if not asked[itemID] then return end
    asked[itemID] = nil
    if next(asked) == nil then waiter:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
    if not redrawing then
        redrawing = true
        C_Timer.After(0, Redraw)
    end
end

local function AskName(itemID)
    if not itemID or asked[itemID] or C_Item.GetItemNameByID(itemID) then return end
    if not waiter then
        waiter = CreateFrame("Frame")
        waiter:SetScript("OnEvent", NameLoaded)
    end
    asked[itemID] = true
    waiter:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    C_Item.RequestLoadItemDataByID(itemID)
end

-- The cost of one craft: { total, missing, made, count, parts }; parts are
-- { itemID, count, price, choices }, the cheapest of a slot's choices.
function Crafts.Cost(recipeID)
    local c = costs[recipeID]
    if c ~= nil then return c or nil end
    local s = Schematic(recipeID)
    c = false
    if s then
        c = { total = 0, missing = 0, parts = {} }
        for _, slot in ipairs(s.reagentSlotSchematics) do
            local need = slot.quantityRequired or 0
            if slot.required and need > 0 then
                local best, bestID
                for _, r in ipairs(slot.reagents or {}) do
                    local p = r.itemID and UnitPrice(r.itemID)
                    if p and (not best or p < best) then best, bestID = p, r.itemID end
                end
                local first = slot.reagents and slot.reagents[1]
                local partID = bestID or (first and first.itemID)
                c.parts[#c.parts + 1] = { itemID = partID, count = need, price = best and best * need,
                                          choices = slot.reagents }
                AskName(partID)
                if best then c.total = c.total + best * need else c.missing = c.missing + 1 end
            end
        end
        if #c.parts == 0 then c = false end
    end
    if c and s.outputItemID then
        c.count = math.max(s.quantityMin or 1, 1)
        local each = ns.AuctionPrice(nil, s.outputItemID)
        c.made = each and math.floor(each * c.count * CUT)
    end
    costs[recipeID] = c
    return c or nil
end

-- New prices: every cost is worked out again when next painted.
function Crafts.Forget()
    wipe(costs)
end

function Crafts.On()
    return ns.DB().craftCost ~= false
end

-- Unpriced here, the row is another extension's.
function Crafts.Applies(row)
    if row.professionRecipeID == nil or not Crafts.On() then return false end
    local c = Crafts.Cost(row.professionRecipeID)
    return c ~= nil and (c.total > 0 or c.missing == 0)
end

function Crafts.Subtext(row)
    local c = Crafts.Cost(row.professionRecipeID)
    if not c then return nil end
    if c.missing > 0 then
        if c.total == 0 then return nil end
        return sformat(L["CRAFT_PARTIAL_FMT"], ns.Coins(c.total), c.missing)
    end
    if not c.made then return sformat(L["CRAFT_MATS_FMT"], ns.Coins(c.total)) end
    local gain = c.made - c.total
    if gain >= 0 then return sformat(L["CRAFT_PROFIT_FMT"], ns.Coins(c.total), ns.Coins(gain)) end
    return sformat(L["CRAFT_LOSS_FMT"], ns.Coins(c.total), ns.Coins(-gain))
end

local function ItemName(itemID)
    return itemID and C_Item.GetItemNameByID(itemID) or L["CRAFT_UNKNOWN_ITEM"]
end

function Crafts.Tooltip(row, _, tooltip)
    local c = Crafts.Cost(row.professionRecipeID)
    if not c then return end
    tooltip:AddLine(" ")
    tooltip:AddLine(L["CRAFT_TOOLTIP_TITLE"])
    for _, part in ipairs(c.parts) do
        local left = sformat(L["CRAFT_PART_FMT"], part.count, ItemName(part.itemID))
        tooltip:AddDoubleLine(left, part.price and ns.Coins(part.price) or L["CRAFT_NO_PRICE"], 1, 1, 1, 1, 1, 1)
    end
    if c.made then
        local made = c.count > 1 and sformat(L["CRAFT_SELLS_MANY_FMT"], c.count) or L["CRAFT_SELLS"]
        tooltip:AddDoubleLine(made, ns.Coins(c.made), 1, 1, 1, 1, 1, 1)
    end
end

-- What one craft still lacks of its reagents, bank counted: { { itemID,
-- count } }, named when a shopping list takes them; nil when nothing is short.
function Crafts.Missing(recipeID)
    local c = Crafts.Cost(recipeID)
    if not c then return nil end
    local parts = {}
    for _, part in ipairs(c.parts) do
        if part.itemID then
            -- A slot's other choices count too (other grades).
            local have = 0
            for _, r in ipairs(part.choices) do
                if r.itemID then have = have + (C_Item.GetItemCount(r.itemID, true, false, true) or 0) end
            end
            if have < part.count then parts[#parts + 1] = { itemID = part.itemID, count = part.count - have } end
        end
    end
    return #parts > 0 and parts or nil
end

-- One craft's gain after the cut, nil while a reagent or the made item has no price.
function Crafts.Profit(row)
    local c = Crafts.Cost(row.professionRecipeID)
    if c and c.missing == 0 and c.made then return c.made - c.total end
    return nil
end

-- @profit's list with nothing typed: the character's own recipes that gain.
function Crafts.Profitable(row)
    return not row.otherProfession and (Crafts.Profit(row) or 0) > 0
end

-- Slot "craft": with several price extensions on, EasyFind shows one's cost.
function Crafts.Start()
    if not (TS and TS.GetRecipeSchematic) then return end
    if API.RegisterRowDecorator then
        API.RegisterRowDecorator({ id = ns.KEY .. "Craft", extension = ns.KEY, slot = "craft", applies = Crafts.Applies,
                                   subtext = Crafts.Subtext, tooltip = Crafts.Tooltip })
    end
    -- @profit: EasyFind orders a scope by sortKey from MINOR 21.
    if (API.MINOR or 0) >= 21 then
        API.RegisterRowDecorator({ id = "profit", extension = ns.KEY, label = L["PROFIT_LABEL"], aliases = { "profit" },
                                   applies = Crafts.Applies, browse = Crafts.Profitable, sortKey = Crafts.Profit })
    elseif Crafts.On() then
        ns.NeedsNewer("5.17.0")
    end
end
