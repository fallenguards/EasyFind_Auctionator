-- Crafts.lua against a stand-in recipe API and price table: a recipe row's
-- reagent cost and the made item's price after the cut. Run: lua tests/test_crafts.lua
local ROOT = (arg and arg[0] or ""):match("^(.-)tests[/\\]") or "./"

local ah = { [2589] = 10, [2996] = 300, [2320] = 50, [4305] = 900 }
local vendor = { [2320] = 10 }
local recipes = {
    -- Bolt of Linen Cloth: 2 Linen Cloth, makes one.
    [2963] = { outputItemID = 2996, quantityMin = 1, reagentSlotSchematics = {
        { required = true, quantityRequired = 2, reagents = { { itemID = 2589 } } } } },
    -- Two choices in a slot (ranks), an optional slot, a vendor thread; makes two.
    [100] = { outputItemID = 4305, quantityMin = 2, reagentSlotSchematics = {
        { required = true, quantityRequired = 3, reagents = { { itemID = 2996 }, { itemID = 2589 } } },
        { required = true, quantityRequired = 1, reagents = { { itemID = 2320 } } },
        { required = false, quantityRequired = 1, reagents = { { itemID = 4305 } } } } },
    -- An enchant: no made item.
    [200] = { reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2589 } } } } },
    -- A reagent never scanned.
    [300] = { outputItemID = 2996, reagentSlotSchematics = {
        { required = true, quantityRequired = 1, reagents = { { itemID = 2589 } } },
        { required = true, quantityRequired = 1, reagents = { { itemID = 9999 } } } } },
}
local asked = 0
C_TradeSkillUI = { GetRecipeSchematic = function(id)
    asked = asked + 1
    local r = recipes[id]
    if not r then error("no recipe") end
    return r
end }
C_AddOns = { IsAddOnLoaded = function(name) return name == "Auctionator" end }
local unloaded, requested = { [9999] = true }, {}
local owned = {}
C_Item = { GetItemNameByID = function(id) if not unloaded[id] then return "item" .. id end end,
           RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end,
           GetItemCount = function(id, bank) return bank and owned[id] or 0 end }
local frames = {}
function CreateFrame()
    local f = { events = {} }
    function f:SetScript(_, fn) self.onEvent = fn end
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    frames[#frames + 1] = f
    return f
end
C_Timer = { After = function(_, fn) fn() end }
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

local decorators, db, redraws, newer = {}, {}, 0, {}
EasyFind = { API = { VERSION = 1, RegisterRowDecorator = function(def) decorators[#decorators + 1] = def end,
                     RedrawRowTooltip = function() redraws = redraws + 1 end } }
local ns = { KEY = "auctionator", L = setmetatable({}, { __index = function(_, k) return k end }),
             AuctionPrice = function(_, id) return ah[id] end, VendorPrice = function(id) return vendor[id] end,
             Coins = function(c) return tostring(c) end, DB = function() return db end,
             NeedsNewer = function(version) newer[#newer + 1] = version end }
assert(loadfile(ROOT .. "Crafts.lua"))("EasyFind_Auctionator", ns)
local Crafts = ns.Crafts

local pass, fail = 0, 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then pass = pass + 1 print("  ok   " .. name) else fail = fail + 1 print("  FAIL " .. name .. "\n       " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

print("== AuctionatorCrafts ==")

check("oneSlot_costAndProfitAfterTheCut", function()
    local c = Crafts.Cost(2963)
    eq(c.total, 20, "2 x 10")
    eq(c.made, math.floor(300 * 0.95), "one made, less 5%")
    eq(Crafts.Subtext({ professionRecipeID = 2963 }), "CRAFT_PROFIT_FMT", "a profit")
end)

check("slotChoices_theCheapest_vendorWhenLower_optionalLeftOut", function()
    local c = Crafts.Cost(100)
    eq(#c.parts, 2, "the optional slot is not a cost")
    eq(c.parts[1].itemID, 2589, "the cheaper choice")
    eq(c.total, 3 * 10 + 10, "3 x 10 and the vendor's 10 over the auction's 50")
    eq(c.made, math.floor(900 * 2 * 0.95), "two made")
end)

check("noMadeItem_matsOnly", function()
    eq(Crafts.Cost(200).made, nil, "an enchant makes no item")
    eq(Crafts.Subtext({ professionRecipeID = 200 }), "CRAFT_MATS_FMT", "mats alone")
end)

check("unpricedReagent_saysHowMany_noProfit", function()
    local c = Crafts.Cost(300)
    eq(c.missing, 1, "one without a price")
    eq(Crafts.Subtext({ professionRecipeID = 300 }), "CRAFT_PARTIAL_FMT", "partial")
end)

check("aLoss_saysLoss", function()
    ah[2996] = 1
    Crafts.Forget()
    eq(Crafts.Subtext({ professionRecipeID = 2963 }), "CRAFT_LOSS_FMT", "sells under its mats")
    ah[2996] = 300
    Crafts.Forget()
end)

check("cached_untilForgotten_schematicReadOnce", function()
    local before = asked
    Crafts.Cost(2963)
    Crafts.Cost(2963)
    eq(asked, before, "cost and schematic both kept")
    ah[2589] = 20
    Crafts.Forget()
    eq(Crafts.Cost(2963).total, 40, "new prices read after Forget")
    eq(asked, before, "the schematic is never asked again")
    ah[2589] = 10
    Crafts.Forget()
end)

check("unknownRecipe_nothing", function()
    eq(Crafts.Cost(424242), nil, "no recipe")
    eq(Crafts.Subtext({ professionRecipeID = 424242 }), nil, "no subtext")
end)

check("applies_recipeRowsOnly_andTheSwitch", function()
    eq(Crafts.Applies({ professionRecipeID = 2963 }), true, "a recipe row")
    eq(Crafts.Applies({ itemID = 2589 }), false, "an item row")
    db.craftCost = false
    eq(Crafts.Applies({ professionRecipeID = 2963 }), false, "switched off")
    db.craftCost = nil
end)

check("tooltip_eachPartAndTheSale", function()
    local lines = {}
    local tip = { AddLine = function(_, t) lines[#lines + 1] = t end,
                  AddDoubleLine = function(_, l, r) lines[#lines + 1] = l .. "=" .. r end }
    Crafts.Tooltip({ professionRecipeID = 100 }, nil, tip)
    eq(#lines, 5, "a gap, the title, two parts, the sale")
    eq(lines[5], "CRAFT_SELLS_MANY_FMT=" .. math.floor(900 * 2 * 0.95), "two made")
end)

check("unloadedReagentName_askedOnce_tooltipDrawnAgainWhenItComes", function()
    Crafts.Forget()
    Crafts.Cost(300)
    local times = 0
    for _, id in ipairs(requested) do if id == 9999 then times = times + 1 end end
    eq(times, 1, "asked for once, however often costed")
    rawset(ns.L, "CRAFT_PART_FMT", "%d x %s")
    local lines = {}
    local tip = { AddLine = function() end, AddDoubleLine = function(_, l) lines[#lines + 1] = l end }
    Crafts.Tooltip({ professionRecipeID = 300 }, nil, tip)
    eq(lines[2], "1 x CRAFT_UNKNOWN_ITEM", "the stand-in name while it loads")
    local waiter = frames[1]
    eq(waiter.events.GET_ITEM_INFO_RECEIVED, true, "waiting for it")
    unloaded[9999] = nil
    waiter.onEvent(waiter, "GET_ITEM_INFO_RECEIVED", 2589)
    eq(redraws, 0, "another item's name redraws nothing")
    waiter.onEvent(waiter, "GET_ITEM_INFO_RECEIVED", 9999)
    eq(redraws, 1, "the tooltip drawn again")
    eq(waiter.events.GET_ITEM_INFO_RECEIVED, nil, "no more waiting")
    wipe(lines)
    Crafts.Tooltip({ professionRecipeID = 300 }, nil, tip)
    eq(lines[2], "1 x item9999", "its name once loaded")
    rawset(ns.L, "CRAFT_PART_FMT", nil)
end)

check("missing_whatOneCraftLacks_bankCounted", function()
    Crafts.Forget()
    owned[2589], owned[2320] = 1, 5
    local short = Crafts.Missing(100)
    eq(#short, 1, "the thread is owned")
    eq(short[1].itemID .. " x" .. short[1].count, "2589 x2", "3 needed, 1 owned")
    owned[2589] = 3
    eq(Crafts.Missing(100), nil, "nothing short")
    eq(Crafts.Missing(424242), nil, "no recipe")
    owned[2589], owned[2320] = nil, nil
end)

check("missing_aSlotsOtherChoice_countsTowardIt", function()
    Crafts.Forget()
    owned[2996], owned[2320] = 2, 1
    local short = Crafts.Missing(100)
    eq(#short, 1, "the thread is owned")
    eq(short[1].itemID .. " x" .. short[1].count, "2589 x1", "3 needed, 2 of the other choice owned")
    owned[2589] = 1
    eq(Crafts.Missing(100), nil, "the two choices together fill the slot")
    owned[2996], owned[2589], owned[2320] = nil, nil, nil
end)

check("missing_aReagentNotNamedYet_isStillShort", function()
    Crafts.Forget()
    unloaded[9999] = true
    local short = Crafts.Missing(300)
    eq(#short, 2, "both reagents")
    eq(short[2].itemID .. " x" .. short[2].count, "9999 x1", "short by its id, its name not loaded")
    unloaded[9999] = nil
end)

check("profit_onlyWithEveryPrice_andOwnRecipesInTheList", function()
    Crafts.Forget()
    eq(Crafts.Profit({ professionRecipeID = 2963 }), math.floor(300 * 0.95) - 20, "sale less mats")
    eq(Crafts.Profit({ professionRecipeID = 300 }), nil, "a reagent without a price")
    eq(Crafts.Profit({ professionRecipeID = 200 }), nil, "nothing made")
    eq(Crafts.Profitable({ professionRecipeID = 2963 }), true, "a gain")
    eq(Crafts.Profitable({ professionRecipeID = 2963, otherProfession = true }), false, "not the character's")
    ah[2996] = 1
    Crafts.Forget()
    eq(Crafts.Profitable({ professionRecipeID = 2963 }), false, "a loss")
    ah[2996] = 300
    Crafts.Forget()
end)

check("start_theCraftSlot_andTheProfitScopeFromMinor21", function()
    Crafts.Start()
    eq(#decorators, 1, "an older EasyFind: the cost alone")
    eq(decorators[1].extension, "auctionator", "under the extension")
    eq(decorators[1].id, "auctionatorCraft", "its own id beside the price slot")
    eq(decorators[1].slot, "craft", "one extension's cost shows")
    eq(#newer, 1, "and the EasyFind that has @profit asked for")
    eq(newer[1], "5.17.0")
    EasyFind.API.MINOR = 21
    Crafts.Start()
    eq(#newer, 1, "an EasyFind that has it: nothing asked")
    local scope = decorators[3]
    eq(scope.id, "profit", "@profit")
    eq(scope.aliases[1], "profit")
    eq(scope.sortKey, Crafts.Profit, "the best first")
    eq(scope.subtext, nil, "the cost is said once, by the craft slot")
    EasyFind.API.MINOR = nil
end)

check("applies_notWhereNoReagentIsPriced", function()
    local kept = ah[2589]
    ah[2589] = nil
    Crafts.Forget()
    eq(Crafts.Applies({ professionRecipeID = 200 }), false, "no reagent priced here")
    ah[2589] = kept
    Crafts.Forget()
    eq(Crafts.Applies({ professionRecipeID = 300 }), true, "one reagent priced: it speaks")
    eq(Crafts.Applies({ professionRecipeID = 424242 }), false, "no such recipe")
end)

check("shippedStrings_formatWithTheirArguments", function()
    local shipped = {}
    assert(loadfile(ROOT .. "Locales/enUS.lua"))("EasyFind_Auctionator", shipped)
    for key, text in pairs(shipped.L) do
        if key:find("_FMT$") then
            eq(text:gsub("%%[ds%%]", ""):find("%", 1, true), nil, key .. " has a bare percent sign")
        end
    end
    eq(string.format(shipped.L["CRAFT_SELLS_MANY_FMT"], 2), "2 made sell for, after the 5% cut", "two made")
end)

print(string.format("%d passed, %d failed", pass, fail))
if fail > 0 then os.exit(1) end
