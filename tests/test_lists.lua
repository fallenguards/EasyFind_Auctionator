-- Lists.lua against a stand-in Auctionator (2026-10-26): a shopping list
-- opens as a linked checklist note and the player's edits there reach the
-- list through Auctionator's API. Run: lua tests/test_lists.lua
local ROOT = (arg and arg[0] or ""):match("^(.-)tests[/\\]") or "./"

-- Auctionator: lists in memory, terms as "name;quantity".
local lists, order, calls = {}, {}, {}
local function Copy(t) local o = {} for i = 1, #t do o[i] = t[i] end return o end
local manager = {
    GetCount = function() return #order end,
    GetByIndex = function(_, i)
        local name = order[i]
        return { GetName = function() return name end, IsTemporary = function() return false end }
    end,
    GetIndexForName = function(_, name)
        for i = 1, #order do if order[i] == name then return i end end
    end,
}
local v1 = {
    GetShoppingListItems = function(_, name) return Copy(lists[name]) end,
    CreateShoppingList = function(_, name, items)
        if not lists[name] then order[#order + 1] = name end
        lists[name] = Copy(items)
        calls[#calls + 1] = "create " .. name .. " [" .. table.concat(items, ",") .. "]"
    end,
    DeleteShoppingListItem = function(_, name, raw)
        for i, r in ipairs(lists[name]) do if r == raw then table.remove(lists[name], i) break end end
        calls[#calls + 1] = "delete " .. raw
    end,
    AlterShoppingListItem = function(_, name, old, new)
        for i, r in ipairs(lists[name]) do if r == old then lists[name][i] = new break end end
        calls[#calls + 1] = "alter " .. old .. " -> " .. new
    end,
    ConvertToSearchString = function(_, term) return term.searchString .. ";" .. (term.quantity or "") end,
    ConvertFromSearchString = function(_, raw)
        local name, qty = raw:match("^(.-);(.*)$")
        return { searchString = name, quantity = tonumber(qty) }
    end,
    MultiSearchAdvanced = function(_, terms)
        calls.lastSearch = terms
        calls[#calls + 1] = "search " .. terms[1].searchString
    end,
}
Auctionator = { API = { v1 = v1 }, Shopping = { ListManager = manager } }

-- EasyFind: the linked-checklist calls recorded; one note.
local note = {}
local registered, provider, addTarget, listAction, cost
local stripRefreshes = 0
EasyFind = { API = {
    VERSION = 1,
    RegisterSearchProvider = function(def) provider = def end,
    RegisterAddTarget = function(def) addTarget = def end,
    RegisterRowDecorator = function(def) cost = def end,
    RegisterListAction = function(def) listAction = def end,
    RefreshListActions = function() stripRefreshes = stripRefreshes + 1 end,
    RefreshSearchProvider = function() end,
    LinkChecklists = function(_, handlers) registered = handlers end,
    LinkedChecklist = function(_, key, _, make) if make then note.key = key end return note.key and 7 or nil end,
    SyncChecklist = function(_, entries) note.entries = entries end,
    SetChecklistRefs = function(_, refs) note.refs = refs end,
    OpenNote = function(id) note.opened = id end,
    ShowDialog = function(opts) note.dialog = opts end,
} }

-- The client: two items it knows by name.
local ITEMS = { ["Linen Cloth"] = 2589, ["Wool Cloth"] = 2592 }
local NAMES = { [2589] = "Linen Cloth", [2592] = "Wool Cloth" }
C_Item = {
    GetItemInfoInstant = function(name) return ITEMS[name], nil, nil, nil, 134000 end,
    GetItemInfo = function(id) return NAMES[id], "item:" .. id end,
    GetItemNameByID = function(id) return NAMES[id] end,
    GetItemIconByID = function(id) return 130000 + id end,
}
C_Timer = { After = function(_, fn) fn() end }
wipe = wipe or function(t) for k in pairs(t) do t[k] = nil end return t end
local watcher
CreateFrame = CreateFrame or function()
    watcher = { events = {} }
    function watcher:SetScript(_, fn) self.fn = fn end
    function watcher:RegisterEvent(e) self.events[e] = true end
    function watcher:UnregisterEvent(e) self.events[e] = nil end
    return watcher
end
IsShiftKeyDown = function() return false end
strtrim = function(str) return (str:gsub("^%s+", ""):gsub("%s+$", "")) end

local db = {}
local ns = { KEY = "auctionator", L = setmetatable({}, { __index = function(_, k) return k end }),
             AtAuctionHouse = function() return false end, Print = function() end, Coins = tostring,
             DB = function() return db end }
assert(loadfile(ROOT .. "Lists.lua"))("EasyFind_Auctionator", ns)
ns.StartLists()

local pass, fail = 0, 0
local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then pass = pass + 1 print("  ok   " .. name) else fail = fail + 1 print("  FAIL " .. name .. "\n       " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

print("== AuctionatorLists ==")
lists["Mats"], order[1] = { "Linen Cloth;20", "Wool Cloth;", "Dust;" }, "Mats"

check("aListOpensAsItsNote", function()
    ns.OpenList("Mats")
    eq(note.opened, 7, "the note opens")
    local e = note.entries
    eq(#e, 3)
    eq(e[1].line.link, "item", "an amount: counted")
    eq(e[1].line.target, 20)
    eq(e[2].line.item, 2592, "no amount: ticked by hand")
    eq(e[2].line.link, nil)
    eq(e[3].line.text, "Dust", "a name the client does not know: its text")
    eq(registered and registered.changed, ns.PushNote, "edits come back to the list")
    eq(registered.category.window, "auctionhouse", "each list note gets the Auction House tag")
end)

check("aListsRow_saysWhatBuyingItAllCosts", function()
    local prices = { [2589] = 100, [2592] = 250 }
    ns.AuctionPrice = function(_, id) return prices[id] end
    ns.L.LIST_COST_FMT, ns.L.LIST_COST_PARTIAL_FMT, ns.L.CRAFT_PART_FMT = "about %s", "about %s, %d without a price", "%d x %s"
    local list
    for _, row in ipairs(provider.rows()) do if row.isList then list = row end end
    eq(cost.applies(list), true, "a list")
    eq(cost.applies({ name = "Linen Cloth", listName = "Mats", itemID = 2589 }), false, "never an item on it")
    eq(cost.subtext(list), "about 2250, 1 without a price", "20 linen and a wool; dust has none")
    local lines = {}
    provider.tooltip(list, { SetText = function() end, AddLine = function() end,
                             AddDoubleLine = function(_, l, r) lines[#lines + 1] = l .. " | " .. r end })
    eq(table.concat(lines, ", "), "20 x Linen Cloth | 2000, Wool Cloth | 250, Dust | ")
    prices = {}
    eq(cost.subtext(list), nil, "nothing scanned: nothing said")
    prices = { [2589] = 100 }
    db.rowPrices = false
    eq(cost.subtext(list), nil, "\"Price on item rows\" off: no prices here either")
    db.rowPrices = nil
end)

check("aLinesAuctionSearch_isTheListsOwnTerm", function()
    calls = {}
    local linen = { id = 1, ref = "Linen Cloth;20", item = 2589, link = "item", target = 20 }
    eq(registered.search(7, "Mats", linen), false, "away from the auction house: not taken")
    ns.AtAuctionHouse = function() return true end
    eq(registered.search(7, "Mats", linen), true)
    eq(calls[1], "search Linen Cloth", "the list's own term searched")
    eq(registered.search(7, "Mats", { id = 3, ref = "Dust;", text = "Dust" }), true, "a plain name too")
    eq(calls[2], "search Dust")
    ns.AtAuctionHouse = function() return false end
end)

check("aNewAmountAltersTheEntry", function()
    calls = {}
    ns.PushNote(7, "Mats", {
        { id = 1, ref = "Linen Cloth;20", item = 2589, link = "item", target = 40 },
        { id = 2, ref = "Wool Cloth;", item = 2592 },
        { id = 3, ref = "Dust;", text = "Dust" },
    })
    eq(table.concat(calls, " | "), "alter Linen Cloth;20 -> Linen Cloth;40")
    eq(note.refs[1], "Linen Cloth;40", "the line now stands for the new entry")
end)

check("aLineAddedAndOneRemoved", function()
    calls = {}
    ns.PushNote(7, "Mats", {
        { id = 1, ref = "Linen Cloth;40", item = 2589, link = "item", target = 40 },
        { id = 3, ref = "Dust;", text = "Dust" },
        { id = 4, text = "Silk Cloth" },
    })
    eq(table.concat(calls, " | "), "delete Wool Cloth; | create Mats [Linen Cloth;40,Dust;,Silk Cloth;]")
    eq(note.refs[4], "Silk Cloth;")
end)

check("anUntouchedNoteWritesNothing", function()
    calls = {}
    ns.PushNote(7, "Mats", {
        { id = 1, ref = "Linen Cloth;40", item = 2589, link = "item", target = 40 },
        { id = 3, ref = "Dust;", text = "Dust" },
        { id = 4, ref = "Silk Cloth;", text = "Silk Cloth" },
        { id = 5, link = "quest", text = "Bring the cloth" },
    })
    eq(#calls, 0, "a quest line is the note's own; the list already matches")
end)

-- Added from a result row while the client has not cached the item: the
-- line still carries the item, so it shows its icon.
check("anItemAddedFromARowKeepsItsIcon", function()
    local rows = addTarget.rows({ itemID = 4306, name = "Silk Cloth" })
    for _, r in ipairs(rows) do
        if r.label == "Mats" then r.onClick() end
    end
    ns.OpenList("Mats")
    local last = note.entries[#note.entries]
    eq(last.ref, "Silk Cloth;")
    eq(last.line.item, 4306, "known by the id the row carried")
end)

-- Picked in the note from the catalog while the client had not cached it
-- (2026-10-27): the list comes back by name and the line stays the item,
-- its count and its quality link with it.
check("anItemPickedInTheNoteStaysTheItem", function()
    NAMES[8836] = "Arthas' Tears"
    ns.PushNote(7, "Mats", {
        { id = 1, ref = "Linen Cloth;40", item = 2589, link = "item", target = 40 },
        { id = 6, item = 8836, link = "item", target = 5 },
    })
    ns.OpenList("Mats")
    local last = note.entries[#note.entries]
    eq(last.ref, "Arthas' Tears;5")
    eq(last.line.item, 8836, "the item, not its name as words")
    eq(last.line.target, 5)
end)

-- A line with no id (a note saved before its lines had ids, Era
-- 2026-11-02: Lists.lua table index is nil) still joins the list.
check("aLineWithNoIdStillJoinsTheList", function()
    calls = {}
    ns.PushNote(7, "Mats", {
        { id = 1, ref = "Linen Cloth;40", item = 2589, link = "item", target = 40 },
        { text = "Mageroyal" },
    })
    eq(table.concat(calls, " | "), "delete Arthas' Tears;5 | create Mats [Linen Cloth;40,Mageroyal;]")
    eq(note.refs[1], "Linen Cloth;40", "the lines with ids keep their entries")
end)

-- A name the client does not know keeps the count typed with it.
check("aNameNotYetKnownKeepsItsCount", function()
    ns.PushNote(7, "Mats", { { id = 7, text = "Mystery Herb", target = 3 } })
    ns.OpenList("Mats")
    local last = note.entries[#note.entries]
    eq(last.line.text, "Mystery Herb")
    eq(last.line.target, 3)
end)

check("anItemOnAListOpensTheList", function()
    note.opened = nil
    provider.select({ name = "Linen Cloth", listName = "Mats", raw = "Linen Cloth;40", term = { searchString = "Linen Cloth" } })
    eq(note.opened, 7, "away from the auction house: the list's note")
end)

-- Notes' + menu: New shopping list asks a name, makes the list empty and
-- opens it as its note.
check("aNewEmptyListFromNotesPlus", function()
    eq(addTarget.newLabel, "MENU_NEW_SHOPPING_LIST")
    note.opened = nil
    addTarget.new()
    note.dialog.onAccept("Herbs")
    eq(#lists["Herbs"], 0, "made empty")
    eq(note.opened, 7, "and opened as its note")
end)

-- The first search row makes a list: it wears EasyFind's create badge, sits
-- under @shopping with nothing typed, and a click asks a name, makes the
-- list empty and opens it as its note.
check("theCreateRowComesFirst", function()
    local rows = provider.rows()
    eq(rows[1].name, "CREATE_LIST")
    eq(rows[1].createRow, true, "the badge's field")
    eq(provider.browse(rows[1]), true)
    eq(provider.tooltip(rows[1]), false, "no tooltip of its own")
    eq(provider.menu(rows[1]), nil, "no menu of its own")
    note.opened, note.dialog = nil, nil
    provider.select(rows[1])
    note.dialog.onAccept("Potions")
    eq(#lists["Potions"], 0, "made empty")
    eq(note.opened, 7, "opened as its note")
end)

-- A note the player made a shopping list becomes a list of its lines, under
-- its title or the next free name; made a checklist again, the list goes
-- (2026-11-02).
check("aNoteMadeAShoppingListBecomesAList", function()
    local lines = { { id = 1, item = 2589, link = "item", target = 5 }, { id = 2, item = 2592 } }
    note.refs = nil
    local key = registered.adopt(12, "Mats", lines)
    eq(key, "Mats 2", "Mats is taken: the next free name")
    eq(#lists["Mats 2"], 2, "its lines")
    eq(lists["Mats 2"][1], "Linen Cloth;5")
    eq(note.refs and note.refs[1], "Linen Cloth;5", "the refs went back")
    manager.GetUnusedName = function(_, prefix) return prefix .. " (new)" end
    eq(registered.adopt(13, "Mats", {}), "Mats (new)", "Auctionator's own free name where it has one")
    manager.GetUnusedName = nil
end)

check("aShoppingListMadeAChecklistAgainLosesItsList", function()
    local deleted
    manager.Delete = function(_, name)
        deleted = name
        for i = 1, #order do if order[i] == name then table.remove(order, i) break end end
        lists[name] = nil
    end
    registered.drop(12, "Mats 2")
    eq(deleted, "Mats 2", "Auctionator's own delete")
    eq(lists["Mats 2"], nil)
    manager.Delete = nil
    registered.drop(13, "Mats (new)")
    eq(#lists["Mats (new)"], 0, "without one the list is emptied")
    registered.drop(14, "Nothing")
end)

-- A typed name EasyFind's catalog knew and the client could not name yet
-- left the list (retail Hearthstone, 2026-11-03): the note's name lists it.
check("anItemTheClientCannotNameYet_listedByTheNotesName", function()
    ns.PushNote(15, "Hearth", { { id = 1, item = 6948, name = "Hearthstone" }, { id = 2, item = 6949 } })
    eq(#lists["Hearth"], 1, "an item with no name anywhere stays out")
    eq(lists["Hearth"][1], "Hearthstone;", "listed by the name Notes gave")
end)

-- EasyFind 5.0.0 moved Notes out (2026-11-04): with no Notes Extension
-- the extension says so once a version, with its page.
check("noNotesExtension_toldOnceAVersion_onlyFromEasyFind5", function()
    local meta = { EasyFind = { Version = "5.0.0" }, EasyFind_Auctionator = { Version = "1.1.1" } }
    C_AddOns = {
        DoesAddOnExist = function(name) return meta[name] ~= nil end,
        GetAddOnMetadata = function(name, field) return meta[name] and meta[name][field] end,
    }
    InCombatLockdown = function() return false end
    rawset(ns.L, "NEED_NOTES_FMT", "Notes need the %s")
    local said = {}
    ns.Print = function(text) said[#said + 1] = text end
    ns.TellNotesMissing()
    eq(#said, 1, "told")
    eq(said[1]:find("easyfind:page:easyfind-notes-extension", 1, true) ~= nil, true, "with the page")
    ns.TellNotesMissing()
    eq(#said, 1, "once a version")
    meta.EasyFind_Auctionator.Version = "1.1.2"
    meta.EasyFind_Notes = { Version = "4.3.0" }
    ns.TellNotesMissing()
    eq(#said, 2, "an old EasyFind's own copy is no extension")
    meta.EasyFind_Auctionator.Version = "1.1.3"
    meta.EasyFind_Notes = { Version = "1.0.0", ["X-Curse-Project-ID"] = "1782460" }
    ns.TellNotesMissing()
    eq(#said, 2, "the extension is there")
    meta.EasyFind_Notes, meta.EasyFind.Version = nil, "4.3.0"
    ns.TellNotesMissing()
    eq(#said, 2, "EasyFind 4 has Notes built in")
end)

-- A recipe row's Add flyout: what one craft still lacks, at those counts.
check("aRecipesAddFlyout_putsItsMissingReagentsOnTheList", function()
    ns.Crafts = { Missing = function(id)
        if id == 2963 then return { { itemID = 2589, count = 2 }, { itemID = 2320, count = 1 } } end
    end }
    local recipe = { professionRecipeID = 2963, name = "Bolt of Linen Cloth" }
    eq(addTarget.applies(recipe), true, "a recipe row")
    v1.CreateShoppingList(nil, "Tailoring", {})
    local pick
    for _, r in ipairs(addTarget.rows(recipe)) do if r.label == "Tailoring" then pick = r end end
    eq(pick ~= nil, true, "the entry shows before the thread's name has loaded")
    NAMES[2320] = "Coarse Thread"
    pick.onClick()
    eq(table.concat(lists["Tailoring"], ","), "Linen Cloth;2,Coarse Thread;1", "each short reagent at its count")
    addTarget.onClick(recipe)
    note.dialog.onAccept("Bolts")
    eq(table.concat(lists["Bolts"], ","), "Linen Cloth;2,Coarse Thread;1", "a new list")
    eq(addTarget.rows({ professionRecipeID = 5, name = "Has everything" }), nil, "nothing short: no entry")
    NAMES[2320] = nil
    addTarget.onClick(recipe)
    note.dialog.onAccept("Early")
    eq(table.concat(lists["Early"], ","), "Linen Cloth;2", "a reagent still unnamed at the click is left out")
    ns.Crafts = nil
end)

-- A reagent the character lacks is out of the client's cache next session:
-- the id kept at the add makes its note line an item, counted.
check("aRecipesReagent_keepsItsItemForTheNote", function()
    ns.Crafts = { Missing = function() return { { itemID = 2320, count = 1 } } end }
    NAMES[2320] = "Coarse Thread"
    addTarget.onClick({ professionRecipeID = 2963, name = "Bolt of Linen Cloth" })
    note.dialog.onAccept("Thread")
    NAMES[2320] = nil
    ns.OpenList("Thread")
    local line = note.entries[1].line
    eq(line.item, 2320, "the item, by the id kept at the add")
    eq(line.link, "item", "counted toward its amount")
    ns.Crafts = nil
end)

-- A Waylaid Crate's parts onto a list at their counts from its Add flyout
-- (Forever, 2026-12-07: "a quick way to add all contents of a waylaid crate
-- to a shopping list to be able to easily compare prices").
check("aCratesAddFlyout_putsEveryPartOnTheListAtItsCount", function()
    local CRATE = 211933
    C_TooltipInfo = { GetItemByID = function(id)
        if id == CRATE then
            return { lines = {
                { leftText = "Waylaid Crate: Expert Parts" },
                { leftText = "Use: Fill the crate with any bundle from the following list:\n- 8 Iron Strut\n- 5 Mithril Tube" },
                { leftText = "- 12 Unstable Trigger" },
                { leftText = "Requires Level 20" },
            } }
        end
        return { lines = { { leftText = "Sword" }, { leftText = "11 - 21 Damage" } } }
    end }
    eq(ns.CrateParts(4000), nil, "a weapon's damage range is no part")
    v1.CreateShoppingList(nil, "Crates", { "Iron Strut;8" })
    local rows = addTarget.rows({ itemID = CRATE, name = "Waylaid Crate: Expert Parts" })
    local pick
    for _, r in ipairs(rows) do if r.label == "Crates" then pick = r end end
    pick.onClick()
    eq(table.concat(lists["Crates"], ","), "Iron Strut;8,Mithril Tube;5,Unstable Trigger;12",
        "each part once, at its count")
    addTarget.onClick({ itemID = CRATE, name = "Waylaid Crate: Expert Parts" })
    note.dialog.onAccept("Expert Parts")
    eq(table.concat(lists["Expert Parts"], ","), "Iron Strut;8,Mithril Tube;5,Unstable Trigger;12", "a new list")
    rows = addTarget.rows({ itemID = 2589, name = "Linen Cloth" })
    eq(rows[#rows].label, "MENU_NEW_LIST", "any other item: itself, as before")
    C_TooltipInfo = nil
end)

-- A whole result list (2026-12-10): one search for every item the house
-- takes, or a shopping list of them away from it.
local BIND = { [10] = 1, [11] = 4, [12] = 2 }   -- on pickup, quest, on equip
local GEAR = { [12] = "INVTYPE_NECK" }
local LOADED = { [2589] = true, [2592] = true, [10] = true, [11] = true, [12] = true }
local LIST_NAMES = { [2589] = "Linen Cloth", [2592] = "Wool Cloth", [10] = "Bound Ring", [11] = "Quest Idol",
                     [12] = "Tundra Necklace", [13] = "Late Gem" }
local function ListWorld()
    C_Item.GetItemInfo = function(id)
        if not LOADED[id] then return nil end
        return LIST_NAMES[id], "item:" .. id, 1, 1, 1, "", "", 1, GEAR[id] or "", 1, 1, 0, 0, BIND[id] or 0
    end
    C_Item.GetItemNameByID = function(id) return LIST_NAMES[id] end
    C_Item.GetItemInfoInstant = function(id) return id, "", "", GEAR[id] or "", 134000 end
end
local ROWS = {
    { itemID = 2589, name = "Linen Cloth" }, { itemID = 10, name = "Bound Ring" }, { itemID = 11, name = "Quest Idol" },
    { itemID = 12, name = "Tundra Necklace" }, { itemID = 2589, name = "Linen Cloth" },
    { itemID = 2592, name = "Wool Cloth", listName = "Mats", raw = "Wool Cloth;" },
}

check("aWholeList_countsWhatTheHouseTakes_eachOnce", function()
    ListWorld()
    eq(type(listAction), "table", "the action is registered")
    eq(listAction.extension, "auctionator")
    eq(ns.ListSearch.Items(ROWS), 2, "soulbound, quest, repeats and list lines are out")
    eq(listAction.label(ROWS), "LIST_SAVE_FMT", "away from the house: a shopping list")
    ns.AtAuctionHouse = function() return true end
    eq(listAction.label(ROWS), "LIST_SEARCH_FMT", "at the house: a search")
    eq(listAction.label({ ROWS[1], ROWS[2] }), nil, "one item: its own row does it")
    db.listSearch = false
    eq(listAction.label(ROWS), nil, "switched off: no button")
    db.listSearch = nil
end)

-- The button's hover says what a saved list is for and hands over the rows
-- it takes.
check("aWholeList_itsHoverSaysWhatItIsForAndWhichItems", function()
    ListWorld()
    ns.AtAuctionHouse = function() return false end
    local tip = listAction.tooltip(ROWS, false)
    eq(tip.text, "LIST_SAVE_TIP", "away from the house: what the list is for")
    eq(#tip.rows, 2, "the rows the click takes, as the button counts them")
    eq(tip.rows[1], ROWS[1])
    eq(tip.rows[2], ROWS[4])
    ns.AtAuctionHouse = function() return true end
    tip = listAction.tooltip(ROWS, false)
    eq(tip.text, nil, "at the house the button's own words say it")
    eq(#tip.rows, 2)
    ns.AtAuctionHouse = function() return false end
end)

-- The button sat over every search with two items somewhere in it, a
-- place search and a dungeon's page among them (2026-12-10).
check("aWholeList_withAnotherKindOfRowInIt_hasNoButton", function()
    ListWorld()
    local mixed = { { name = "Auction House", mapID = 1454 }, ROWS[1], ROWS[4] }
    eq(listAction.label(mixed), nil, "away from the house")
    ns.AtAuctionHouse = function() return true end
    eq(listAction.label(mixed), nil, "at the house too")
    eq(listAction.label({ ROWS[1], ROWS[4] }), "LIST_SEARCH_FMT", "the same items alone: the button")
    ns.AtAuctionHouse = function() return false end
end)

check("aWholeList_atTheHouse_oneSearch_gearByOpenName", function()
    ListWorld()
    ns.AtAuctionHouse = function() return true end
    listAction.onClick(ROWS)
    local terms = calls.lastSearch
    eq(#terms, 2)
    eq(terms[1].searchString, "Linen Cloth")
    eq(terms[1].isExact, true, "a material: its exact name")
    eq(terms[2].searchString, "Tundra Necklace")
    eq(terms[2].isExact, false, "gear: its suffixed drops too")
end)

-- A ranking named "Lodestone Necklace of the Elder" and the search brought
-- back every Lodestone Necklace (2026-12-11).
check("aWholeList_aRowNamedForOneSuffix_isSearchedByThatNameAlone", function()
    ListWorld()
    ns.AtAuctionHouse = function() return true end
    listAction.onClick({ ROWS[1], { itemID = 12, name = "Tundra Necklace of the Elder" } })
    local terms = calls.lastSearch
    eq(#terms, 2)
    eq(terms[2].searchString, "Tundra Necklace of the Elder")
    eq(terms[2].isExact, true, "that suffix, no other")
    listAction.onClick({ { itemID = 2589, name = "Linen Cloth (20)" }, ROWS[4] })
    terms = calls.lastSearch
    eq(terms[1].searchString, "Linen Cloth", "no gear: the client's name, whatever the row adds to it")
    eq(terms[1].isExact, true)
    ns.AtAuctionHouse = function() return false end
end)

check("aWholeList_awayFromTheHouse_aShoppingListOfThem", function()
    ListWorld()
    ns.AtAuctionHouse = function() return false end
    note.dialog = nil
    listAction.onClick(ROWS)
    note.dialog.onAccept("Neck upgrades")
    eq(table.concat(lists["Neck upgrades"], ","), "Linen Cloth;,Tundra Necklace;", "each sellable item once")
    listAction.onClick(ROWS)
    note.dialog.onAccept("Neck upgrades")
    eq(#lists["Neck upgrades"], 2, "saved again: nothing twice")
end)

check("aWholeList_anItemNotLoadedYet_countsUntilItSays", function()
    ListWorld()
    local rows = { ROWS[1], ROWS[4], { itemID = 13, name = "Late Gem" } }
    eq(ns.ListSearch.Items(rows), 3, "unknown yet: counted")
    eq(watcher.events.GET_ITEM_INFO_RECEIVED, true, "asked once, answered by the event")
    LOADED[13], BIND[13] = true, 1
    local before = stripRefreshes
    watcher.fn(watcher, "GET_ITEM_INFO_RECEIVED", 13, true)
    eq(ns.ListSearch.Items(rows), 2, "soulbound after all: out")
    eq(stripRefreshes, before + 1, "the button's number follows")
    eq(watcher.events.GET_ITEM_INFO_RECEIVED, nil, "nothing left to hear: the event is let go")
end)

print(("%d passed, %d failed"):format(pass, fail))
if fail > 0 then os.exit(1) end
