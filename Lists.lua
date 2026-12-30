-- Auctionator's shopping lists as EasyFind rows: a Create shopping list
-- row, then each list and each of its items, found by name. At the
-- auction house a click searches; away from it a list opens as a
-- checklist note in EasyFind's Notes, kept in step both ways, and an item
-- is looked up. Writes go through Auctionator's API only, on the player's
-- own pick or edit.
local ADDON, ns = ...
local API = EasyFind and EasyFind.API
if ns.tooOld or not (API and API.VERSION == 1) then return end

local L = ns.L
local KEY = ns.KEY
if not KEY then return end   -- Auctionator absent: Prices.lua set nothing up
local MAX_TOOLTIP_ITEMS = 12

local C_Item = C_Item
local IsShiftKeyDown = IsShiftKeyDown
local sformat, tconcat, mmin = string.format, table.concat, math.min

-- Auctionator's list functions and manager, bound at login.
local S = { ready = false }

local NEED = { items = "GetShoppingListItems", create = "CreateShoppingList", delete = "DeleteShoppingListItem",
               toString = "ConvertToSearchString", fromString = "ConvertFromSearchString", search = "MultiSearchAdvanced" }
local MANAGER = { "GetCount", "GetByIndex", "GetIndexForName" }

-- The API names no way to list the lists: their names come from the manager.
local function Bind()
    local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
    local manager = Auctionator and Auctionator.Shopping and Auctionator.Shopping.ListManager
    if not (v1 and manager) then return false end
    for k, name in pairs(NEED) do
        if type(v1[name]) ~= "function" then return false end
        S[k] = v1[name]
    end
    for i = 1, #MANAGER do
        if type(manager[MANAGER[i]]) ~= "function" then return false end
    end
    S.manager = manager
    S.alter = type(v1.AlterShoppingListItem) == "function" and v1.AlterShoppingListItem or nil
    return true
end

function ns.ListsReady() return S.ready end

-- The player's lists in Auctionator's order; temporary search lists left out.
local function EachList(fn)
    local m = S.manager
    for i = 1, m:GetCount() do
        local list = m:GetByIndex(i)
        if not (list.IsTemporary and list:IsTemporary()) then fn(list:GetName()) end
    end
end

local function HasList(name) return S.manager:GetIndexForName(name) ~= nil end

local function Items(name) return S.items(ADDON, name) end

-- ==== terms =================================================================

local function Range(min, max)
    if min and max then return sformat(L["RANGE_FMT"], min, max) end
    if min then return sformat(L["RANGE_MIN_FMT"], min) end
    return sformat(L["RANGE_MAX_FMT"], max)
end

-- What a term asks for beyond the name, as short parts.
local function TermParts(term, out)
    if term.quantity then out[#out + 1] = sformat(L["TERM_QTY_FMT"], term.quantity) end
    if term.tier then out[#out + 1] = sformat(L["TERM_TIER_FMT"], term.tier) end
    if term.minItemLevel or term.maxItemLevel then
        out[#out + 1] = sformat(L["TERM_ILVL_FMT"], Range(term.minItemLevel, term.maxItemLevel))
    end
    if term.minLevel or term.maxLevel then out[#out + 1] = sformat(L["TERM_LEVEL_FMT"], Range(term.minLevel, term.maxLevel)) end
    if term.minCraftedLevel or term.maxCraftedLevel then
        out[#out + 1] = sformat(L["TERM_CRAFTED_FMT"], Range(term.minCraftedLevel, term.maxCraftedLevel))
    end
    if term.minPrice or term.maxPrice then
        out[#out + 1] = sformat(L["TERM_PRICE_FMT"], Range(term.minPrice and ns.Coins(term.minPrice), term.maxPrice and ns.Coins(term.maxPrice)))
    end
    local quality = term.quality and _G["ITEM_QUALITY" .. term.quality .. "_DESC"]
    if quality then
        local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[term.quality]
        out[#out + 1] = color and color.color and color.color:WrapTextInColorCode(quality) or quality
    end
    local expansion = term.expansion and _G["EXPANSION_NAME" .. term.expansion]
    if expansion then out[#out + 1] = expansion end
    return out
end

-- Item ids by name, kept when EasyFind adds an item to a list: the client
-- finds a name only once the item is in its cache.
local function KnownIDs()
    local db = ns.DB()
    db.itemIDs = db.itemIDs or {}
    return db.itemIDs
end

-- The item behind a term's name: its id, icon and link; nil for a name
-- neither the client nor an earlier add knows.
local function ItemOf(name)
    local id, _, _, _, icon = C_Item.GetItemInfoInstant(name)
    id = id or KnownIDs()[name]
    if not id then return nil end
    icon = icon or (C_Item.GetItemIconByID and C_Item.GetItemIconByID(id))
    local link = select(2, C_Item.GetItemInfo(id))
    return id, icon, link or ("item:" .. id)
end

local function ListTerms(listName)
    local items = Items(listName)
    for i = 1, #items do items[i] = S.fromString(ADDON, items[i]) end
    return items
end

-- A search at the auction house; a line when it is closed.
function ns.SearchTerms(terms)
    if not S.ready then return end
    if not ns.AtAuctionHouse() then return ns.Print(L["NEED_AH"]) end
    S.search(ADDON, terms)
end

-- ==== writes ================================================================

-- A term onto a list through Auctionator's API: the list is written back
-- whole with the term appended (the API has no append of its own).
local function AddToList(listName, raw, shownName, itemID)
    if itemID and shownName then KnownIDs()[shownName] = itemID end
    local items = HasList(listName) and Items(listName) or {}
    for i = 1, #items do
        if items[i] == raw then return ns.Print(sformat(L["ALREADY_FMT"], shownName, listName)) end
    end
    items[#items + 1] = raw
    S.create(ADDON, listName, items)
    ns.Print(sformat(L["ADDED_FMT"], shownName, listName))
end

-- Without a raw term the item's exact name is the term.
local function TermOf(name, raw)
    return raw or S.toString(ADDON, { searchString = name, isExact = true })
end

-- Asks for a list name and makes the list with the item on it.
function ns.NewListWith(name, raw, itemID)
    if not S.ready then return end
    raw = TermOf(name, raw)
    API.ShowDialog({
        text = L["DIALOG_NEW_LIST"], acceptText = L["DIALOG_CREATE"], hasEditBox = true,
        onAccept = function(value)
            value = value and strtrim(value) or ""
            if value ~= "" then AddToList(value, raw, name, itemID) end
        end,
    })
end

-- Asks for a name and makes an empty list, opened as its note.
function ns.NewList()
    if not S.ready then return end
    API.ShowDialog({
        text = L["DIALOG_NEW_LIST"], acceptText = L["DIALOG_CREATE"], hasEditBox = true,
        onAccept = function(value)
            value = value and strtrim(value) or ""
            if value == "" then return end
            if not HasList(value) then S.create(ADDON, value, {}) end
            ns.OpenList(value)
        end,
    })
end

-- The flyout: each list the term is not on, then a new one.
function ns.AddToListRows(name, exceptList, raw, itemID)
    if not S.ready then return nil end
    raw = TermOf(name, raw)
    local rows = {}
    EachList(function(listName)
        if listName ~= exceptList then
            rows[#rows + 1] = { kind = "action", label = listName, onClick = function() AddToList(listName, raw, name, itemID) end }
        end
    end)
    if #rows > 0 then rows[#rows + 1] = { kind = "separator" } end
    rows[#rows + 1] = { kind = "action", label = L["MENU_NEW_LIST"], onClick = function() ns.NewListWith(name, raw, itemID) end }
    return rows
end

-- ==== a crate's parts =======================================================

-- A crate filled from a list ("- 8 Iron Strut" lines under its Use, a
-- Waylaid Crate, 2026-12-07): its parts, each name and count; nil for any
-- other item.
function ns.CrateParts(itemID)
    local get = C_TooltipInfo and C_TooltipInfo.GetItemByID
    local ok, data = false, nil
    if get and itemID then ok, data = pcall(get, itemID) end
    if not (ok and type(data) == "table" and type(data.lines) == "table") then return nil end
    local parts = {}
    for _, line in ipairs(data.lines) do
        local text = type(line.leftText) == "string" and line.leftText or ""
        for piece in text:gmatch("[^\n]+") do
            local count, name = piece:match("^%s*%-%s*(%d+)%s+(.-)%s*$")
            if count and name ~= "" then parts[#parts + 1] = { name = name, count = tonumber(count) } end
        end
    end
    return #parts > 0 and parts or nil
end

-- Every part onto a list at its count, those on it already left as they are.
local function AddPartsToList(listName, parts, crateName)
    local items = HasList(listName) and Items(listName) or {}
    local have, added = {}, 0
    for i = 1, #items do have[items[i]] = true end
    for _, part in ipairs(parts) do
        -- A reagent comes by id: named here, once loaded.
        local name = part.name or C_Item.GetItemNameByID(part.itemID)
        local raw = name and S.toString(ADDON, { searchString = name, isExact = true, quantity = part.count })
        if raw and not have[raw] then
            items[#items + 1], have[raw], added = raw, true, added + 1
            if part.itemID then KnownIDs()[name] = part.itemID end
        end
    end
    S.create(ADDON, listName, items)
    ns.Print(sformat(L["PARTS_ADDED_FMT"], added, crateName, listName))
end

function ns.NewListWithParts(parts, crateName)
    if not S.ready then return end
    API.ShowDialog({
        text = L["DIALOG_NEW_LIST"], acceptText = L["DIALOG_CREATE"], hasEditBox = true,
        onAccept = function(value)
            value = value and strtrim(value) or ""
            if value ~= "" then AddPartsToList(value, parts, crateName) end
        end,
    })
end

-- The flyout for a crate: each list, then a new one, taking all its parts.
function ns.AddPartsRows(parts, crateName)
    if not S.ready then return nil end
    local rows = {}
    EachList(function(listName)
        rows[#rows + 1] = { kind = "action", label = listName,
                            onClick = function() AddPartsToList(listName, parts, crateName) end }
    end)
    if #rows > 0 then rows[#rows + 1] = { kind = "separator" } end
    rows[#rows + 1] = { kind = "action", label = L["MENU_NEW_LIST"],
                        onClick = function() ns.NewListWithParts(parts, crateName) end }
    return rows
end

-- ==== the list as a note ====================================================

-- Each list opens as a checklist note in EasyFind's Notes: the note follows
-- the list, and the player's edits there are written to it. An entry is an
-- item line counted toward its quantity when the client knows its name,
-- else a line ticked by hand; a note's quest, gold or level lines stay its own.
local LINKS = API.LinkChecklists ~= nil

local function EntryOf(raw)
    local term = S.fromString(ADDON, raw)
    local id = ItemOf(term.searchString)
    local line
    if id and term.quantity then
        line = { link = "item", item = id, target = term.quantity }
    elseif id then
        line = { item = id }
    else
        line = { text = term.searchString, target = term.quantity }
    end
    return { ref = raw, line = line }
end

local function Entries(listName)
    local out, items = {}, Items(listName)
    for i = 1, #items do out[i] = EntryOf(items[i]) end
    return out
end

-- A note line as the entry it stands for: the old entry's other asks kept
-- (tier, item level, price), its name and quantity the line's.
local function RawOf(line)
    if line.link and line.link ~= "item" then return nil end
    local name = line.text
    if (name or "") == "" and line.item then name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(line.item) end
    -- The client has no name yet: EasyFind's, as the player typed it.
    if (name or "") == "" then name = line.name end
    if (name or "") == "" then return line.ref end
    -- The list comes back by name: the name keeps its item.
    if line.item then KnownIDs()[name] = line.item end
    local term = line.ref and S.fromString(ADDON, line.ref) or { isExact = true }
    term.searchString = name
    term.quantity = line.target
    return S.toString(ADDON, term)
end

local function SetOf(list)
    local set = {}
    for i = 1, #list do set[list[i]] = true end
    return set
end

local function Same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

-- The player's edits to a list's note, written to the list: a changed
-- entry altered in place, a removed one deleted, and the list written
-- whole when an entry is new or the order moved.
function ns.PushNote(noteID, listName, lines)
    if not S.ready then return end
    local want, refs = {}, {}
    for _, line in ipairs(lines) do
        local raw = RawOf(line)
        if raw then
            want[#want + 1] = raw
            -- A line from a note saved before lines had ids: in the list, no ref.
            if line.id then refs[line.id] = raw end
        end
    end
    if HasList(listName) then
        local have = SetOf(Items(listName))
        for _, line in ipairs(lines) do
            local raw = refs[line.id]
            if S.alter and line.ref and raw and line.ref ~= raw and have[line.ref] and not have[raw] then
                S.alter(ADDON, listName, line.ref, raw)
                have[line.ref], have[raw] = nil, true
            end
        end
        local wanted = SetOf(want)
        for raw in pairs(have) do
            if not wanted[raw] then S.delete(ADDON, listName, raw) end
        end
    end
    if not (HasList(listName) and Same(Items(listName), want)) then S.create(ADDON, listName, want) end
    API.SetChecklistRefs(noteID, refs)
end

-- A note the player made a shopping list: a new list of its lines, under
-- its title or the next free name, which the note follows from then on.
local function Adopt(noteID, title, lines)
    if not S.ready then return nil end
    local name = strtrim(title or "")
    if name == "" then name = L["NOTE_CATEGORY"] end
    if S.manager.GetUnusedName then
        name = S.manager:GetUnusedName(name)
    else
        local base, n = name, 1
        while HasList(name) do n = n + 1; name = base .. " " .. n end
    end
    S.create(ADDON, name, {})
    ns.PushNote(noteID, name, lines)
    return name
end

-- The note made a checklist again (EasyFind asked first): its list goes.
-- Auctionator's own delete where it has one, else the list is emptied.
local function Drop(_, listName)
    if not (S.ready and HasList(listName)) then return end
    if S.manager.Delete then
        S.manager:Delete(listName)
        return
    end
    for _, raw in ipairs(Items(listName)) do S.delete(ADDON, listName, raw) end
end

-- A list into its note, when it has one (made when make).
local function SyncNote(listName, make)
    local id = LINKS and API.LinkedChecklist(KEY, listName, listName, make)
    if id then API.SyncChecklist(id, Entries(listName)) end
    return id
end

function ns.OpenList(listName)
    local id = S.ready and SyncNote(listName, true)
    if id then return API.OpenNote(id) end
    API.ShowScope(KEY, listName)
end

if LINKS then
    API.LinkChecklists(KEY, {
        -- Filed under their own category, each with the Auction House tag.
        category = { key = "ShoppingLists", label = L["NOTE_CATEGORY"], window = "auctionhouse" },
        -- Names typed in the note are items, with a count each.
        items = true,
        changed = ns.PushNote,
        -- A note made a shopping list becomes a list; made a checklist again, it goes.
        adopt = Adopt,
        drop = Drop,
        -- A line's auction search (Search AH on its menu, Ctrl+click on
        -- it): the list's own term, exact match and all.
        search = function(_, _, line)
            if not (S.ready and ns.AtAuctionHouse()) then return false end
            local raw = RawOf(line)
            if not raw then return false end
            ns.SearchTerms({ S.fromString(ADDON, raw) })
            return true
        end,
        shown = function(noteID, listName)
            if S.ready and HasList(listName) then API.SyncChecklist(noteID, Entries(listName)) end
        end,
    })
end

-- ==== rows ==================================================================

local function ListSubtext(n)
    if n == 0 then return L["LIST_SUBTEXT_EMPTY"] end
    if n == 1 then return L["LIST_SUBTEXT_ONE"] end
    return sformat(L["LIST_SUBTEXT_FMT"], n)
end

-- What buying the whole list costs at the last scan: the copper, and how
-- many of its items have no price; nil with none priced.
local function ListCost(items)
    local total, missing = 0, 0
    for i = 1, #items do
        local term = S.fromString(ADDON, items[i])
        local id, _, link = ItemOf(term.searchString)
        local price = id and ns.AuctionPrice(link, id)
        if price then total = total + price * (term.quantity or 1) else missing = missing + 1 end
    end
    if missing == #items then return nil end
    return total, missing
end

-- After a list row's own subtext: its cost, read as the row is drawn.
local function CostText(row)
    if not S.ready or ns.DB().rowPrices == false then return nil end
    local total, missing = ListCost(Items(row.listName))
    if not total then return nil end
    if missing > 0 then return sformat(L["LIST_COST_PARTIAL_FMT"], ns.Coins(total), missing) end
    return sformat(L["LIST_COST_FMT"], ns.Coins(total))
end

-- The create row first: EasyFind's green plus badge (createRow), a click
-- asks the new list's name.
local function Rows()
    if not S.ready then return {} end
    local out = { { name = L["CREATE_LIST"], isCreate = true, createRow = true,
                    searchCommandDesc = L["CREATE_LIST_SUB"], keywords = { "shopping", "list", "new" } } }
    EachList(function(listName)
        local items = Items(listName)
        out[#out + 1] = { name = listName, listName = listName, isList = true,
                          searchCommandDesc = ListSubtext(#items), keywords = { "shopping", "list" } }
        for i = 1, #items do
            local term = S.fromString(ADDON, items[i])
            local parts = TermParts(term, {})
            local id, icon = ItemOf(term.searchString)
            local desc = sformat(L["ITEM_SUBTEXT_FMT"], listName)
            if #parts > 0 then desc = desc .. ", " .. tconcat(parts, ", ") end
            out[#out + 1] = { name = term.searchString, listName = listName, raw = items[i], term = term,
                              searchCommandDesc = desc, icon = icon, itemID = id, keywords = { listName } }
        end
    end)
    return out
end

local function InsertChatLink(link)
    local active = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
    if active and active:IsShown() then
        active:Insert(link)
    elseif not (ChatEdit_InsertLink and ChatEdit_InsertLink(link)) and ChatFrame_OpenChat then
        ChatFrame_OpenChat(link)
    end
end

-- At the auction house a click searches the list or the term; elsewhere
-- a list shows its items in the bar and an item is looked up. Shift
-- links a known item in chat.
local function Select(row)
    if not S.ready then return end
    if row.isCreate then return ns.NewList() end
    if row.isList then
        if ns.AtAuctionHouse() then return ns.SearchTerms(ListTerms(row.listName)) end
        return ns.OpenList(row.listName)
    end
    if IsShiftKeyDown() and row.itemID then
        local _, _, link = ItemOf(row.name)
        return InsertChatLink(link)
    end
    if ns.AtAuctionHouse() then return ns.SearchTerms({ row.term }) end
    ns.OpenList(row.listName)
end

local function Hint(row)
    if not S.ready then return nil end
    if row.isCreate then return { click = L["HINT_CREATE"] } end
    local at = ns.AtAuctionHouse()
    if row.isList then return { click = at and L["HINT_SEARCH"] or L["HINT_SHOW_LIST"] } end
    return { click = at and L["HINT_SEARCH"] or L["HINT_SHOW_LIST"], shift = row.itemID and L["HINT_LINK"] or nil }
end

-- A list: its items with their last prices. An item: the item's own
-- tooltip, then its list and what the term asks for.
local function Tooltip(row, tt)
    if not S.ready or row.isCreate then return false end
    if row.isList then
        tt:SetText(row.name, 1, 1, 1)
        local items = Items(row.listName)
        for i = 1, mmin(#items, MAX_TOOLTIP_ITEMS) do
            local term = S.fromString(ADDON, items[i])
            local id, _, link = ItemOf(term.searchString)
            local price = id and ns.AuctionPrice(link, id)
            local count = term.quantity or 1
            tt:AddDoubleLine(count > 1 and sformat(L["CRAFT_PART_FMT"], count, term.searchString) or term.searchString,
                price and ns.Coins(price * count) or "", 1, 1, 1, 1, 1, 1)
        end
        if #items > MAX_TOOLTIP_ITEMS then tt:AddLine(sformat(L["TT_MORE_FMT"], #items - MAX_TOOLTIP_ITEMS), 0.7, 0.7, 0.7) end
        return true
    end
    local id = ItemOf(row.name)
    if id then tt:SetItemByID(id) else tt:SetText(row.name, 1, 1, 1) end
    tt:AddLine(" ")
    tt:AddLine(sformat(L["TT_ON_LIST_FMT"], row.listName), 1, 0.82, 0)
    local parts = TermParts(row.term, {})
    if #parts > 0 then tt:AddLine(tconcat(parts, ", "), 1, 1, 1) end
    return true
end

local function Menu(row)
    if not S.ready or row.isCreate then return nil end
    local rows = {}
    if ns.AtAuctionHouse() then
        rows[#rows + 1] = { kind = "action", label = L["MENU_SEARCH"], onClick = function()
            if row.isList then ns.SearchTerms(ListTerms(row.listName)) else ns.SearchTerms({ row.term }) end
        end }
    end
    if row.isList then
        rows[#rows + 1] = { kind = "action", label = L["MENU_OPEN_LIST"], onClick = function() ns.OpenList(row.listName) end }
        return rows
    end
    rows[#rows + 1] = { kind = "action", label = L["MENU_FIND"], onClick = function() API.OpenSearch(row.name) end }
    if not API.RegisterAddTarget then
        rows[#rows + 1] = { kind = "menu", label = L["MENU_ADD"], rows = function() return ns.AddToListRows(row.name, row.listName, row.raw) end }
    end
    rows[#rows + 1] = { kind = "action", label = sformat(L["MENU_REMOVE_FMT"], row.listName), onClick = function()
        S.delete(ADDON, row.listName, row.raw)
        ns.Print(sformat(L["REMOVED_FMT"], row.name, row.listName))
    end }
    return rows
end

-- ==== registration ==========================================================

API.RegisterSearchProvider({
    key = KEY,
    label = L["PROVIDER_LABEL"],
    category = L["CATEGORY"],
    extension = KEY,
    eager = true,
    words = { "shopping", "list", "lists" },
    aliases = { "shopping", "shoppinglist", "shoppinglists" },
    rows = Rows,
    select = Select,
    tooltip = Tooltip,
    hint = Hint,
    menu = Menu,
    -- Nothing typed: the create row and the lists; a list's name finds its items.
    browse = function(row) return row.isList == true or row.isCreate == true end,
})

-- The cost beside a list's count. No price slot: that one is an item row's.
if API.RegisterRowDecorator then
    API.RegisterRowDecorator({ id = KEY .. "Cost", extension = KEY, label = L["PROVIDER_LABEL"],
                               applies = function(row) return row.isList == true and row.listName ~= nil end,
                               subtext = CostText })
end

-- An item row's name as the client shows it; a list item's own term name.
local function RowName(row)
    if row.raw and row.listName then return row.name end
    return C_Item.GetItemNameByID and C_Item.GetItemNameByID(row.itemID) or row.name
end

-- Shopping lists sit in the result menu's Add flyout, beside EasyFind's
-- own, for an item row and for an item on a list (the other lists).
if API.RegisterAddTarget then
    API.RegisterAddTarget({
        key = KEY, extension = KEY, label = L["ADD_TARGET"], fullLabel = L["MENU_ADD"],
        applies = function(row)
            return S.ready and (row.itemID ~= nil or row.professionRecipeID ~= nil
                or (row.raw ~= nil and row.listName ~= nil and not row.isList))
        end,
        rows = function(row)
            if row.raw and row.listName then return ns.AddToListRows(row.name, row.listName, row.raw) end
            -- A recipe: the reagents one craft still lacks.
            if row.professionRecipeID then
                local short = ns.Crafts and ns.Crafts.Missing(row.professionRecipeID)
                return short and ns.AddPartsRows(short, row.name) or nil
            end
            local parts = ns.CrateParts(row.itemID)
            if parts then return ns.AddPartsRows(parts, RowName(row)) end
            return ns.AddToListRows(RowName(row), nil, nil, row.itemID)
        end,
        -- The entry's own click: a new list (the lists open on hover).
        onClick = function(row)
            if row.professionRecipeID then
                local short = ns.Crafts and ns.Crafts.Missing(row.professionRecipeID)
                if short then ns.NewListWithParts(short, row.name) end
                return
            end
            local parts = not row.listName and ns.CrateParts(row.itemID)
            if parts then return ns.NewListWithParts(parts, RowName(row)) end
            ns.NewListWith(RowName(row), row.listName and row.raw or nil, row.itemID)
        end,
        -- An empty one, from Notes' + menu.
        new = ns.NewList, newLabel = L["MENU_NEW_SHOPPING_LIST"],
    })
end

local pending = false
function ns.RefreshLists()
    if pending or not S.ready then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        API.RefreshSearchProvider(KEY)
        EachList(function(listName) SyncNote(listName, false) end)
    end)
end

-- Auctionator's own list events, when its bus and their names are there.
local listener = { ReceiveEvent = function() ns.RefreshLists() end }
local function WatchLists()
    local bus = Auctionator.EventBus
    local events = Auctionator.Shopping and Auctionator.Shopping.Events
    if not (bus and type(bus.Register) == "function" and type(events) == "table") then return end
    local names = {}
    for _, k in ipairs({ "ListMetaChange", "ListItemChange", "ListImportFinished" }) do
        if events[k] then names[#names + 1] = events[k] end
    end
    if #names > 0 then bus:Register(listener, names) end
end

function ns.StartLists()
    if not Bind() then return ns.Print(L["NOT_READY_LISTS"]) end
    S.ready = true
    WatchLists()
    API.RefreshSearchProvider(KEY)
end

-- EasyFind 5.0.0 made Notes an addon of its own: with no Notes Extension
-- the lists' Notes side is gone, so each version of this one says so
-- once, with the extension's page (EasyFind opens the link).
local NOTES_PROJECT = "1782460"
local NOTES_PAGE = "|cff70d6ff|Heasyfind:page:easyfind-notes-extension|h[EasyFind: Notes Extension]|h|r"

function ns.TellNotesMissing()
    local GetMeta = C_AddOns and C_AddOns.GetAddOnMetadata
    local Exists = C_AddOns and C_AddOns.DoesAddOnExist
    if not (GetMeta and Exists) or InCombatLockdown() then return end
    local core = tonumber((GetMeta("EasyFind", "Version") or ""):match("^(%d+)"))
    if not core or core < 5 then return end
    -- An older EasyFind's own copy of Notes is no extension: no project ID.
    if Exists("EasyFind_Notes") and GetMeta("EasyFind_Notes", "X-Curse-Project-ID") == NOTES_PROJECT then return end
    local version = GetMeta(ADDON, "Version")
    local db = ns.DB()
    if db.notesToldFor == version then return end
    db.notesToldFor = version
    ns.Print(L["NEED_NOTES_FMT"]:format(NOTES_PAGE))
end

-- ==== a whole result list ====================================================

-- Above a result list that is all items, two or more of them the auction
-- house's: at the house one search for all of them, away from it a
-- shopping list of them. Soulbound and quest items are out by the game's
-- bind type; an item the client has not loaded counts until it has.
local ListSearch = { bind = {}, asked = {}, seen = {}, MIN = 2 }
ns.ListSearch = ListSearch

local UNSELLABLE_BIND = { [1] = true, [4] = true }   -- on pickup, quest

local function BindOf(itemID)
    local name, _, _, _, _, _, _, _, _, _, _, _, _, bindType = C_Item.GetItemInfo(itemID)
    return name ~= nil, bindType
end

function ListSearch.Settled()
    ListSearch.pending = false
    if API.RefreshListActions then API.RefreshListActions() end
end

function ListSearch.Loaded(frame, _, itemID)
    local asked = ListSearch.asked
    if not asked[itemID] then return end
    asked[itemID] = nil
    local loaded, bindType = BindOf(itemID)
    ListSearch.bind[itemID] = not (loaded and UNSELLABLE_BIND[bindType])
    if next(asked) == nil then frame:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
    if not ListSearch.pending then
        ListSearch.pending = true
        C_Timer.After(0.3, ListSearch.Settled)
    end
end

function ListSearch.Sellable(itemID)
    local known = ListSearch.bind[itemID]
    if known ~= nil then return known end
    if ListSearch.asked[itemID] then return true end
    local loaded, bindType = BindOf(itemID)
    if loaded then
        known = not UNSELLABLE_BIND[bindType]
        ListSearch.bind[itemID] = known
        return known
    end
    ListSearch.asked[itemID] = true
    local frame = ListSearch.frame
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", ListSearch.Loaded)
        ListSearch.frame = frame
    end
    frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    return true
end

-- The rows' items the house takes, each once: their count, the rows into out.
function ListSearch.Items(rows, out)
    local seen = ListSearch.seen
    wipe(seen)
    local n = 0
    for i = 1, #rows do
        local row = rows[i]
        local id = row.itemID
        if id and not row.listName and not seen[id] and ListSearch.Sellable(id) then
            seen[id] = true
            n = n + 1
            if out then out[n] = row end
        end
    end
    return n
end

-- A place or a window among the rows: the search was for something else.
function ListSearch.AllItems(rows)
    for i = 1, #rows do
        if not rows[i].itemID then return false end
    end
    return true
end

function ListSearch.Label(rows)
    if not S.ready or ns.DB().listSearch == false or not ListSearch.AllItems(rows) then return nil end
    local n = ListSearch.Items(rows)
    if n < ListSearch.MIN then return nil end
    return sformat(ns.AtAuctionHouse() and L["LIST_SEARCH_FMT"] or L["LIST_SAVE_FMT"], n)
end

-- The button's hover: what a saved list is for, over the rows it takes.
function ListSearch.Tip(rows)
    if not S.ready then return nil end
    local picked = {}
    ListSearch.Items(rows, picked)
    return { text = not ns.AtAuctionHouse() and L["LIST_SAVE_TIP"] or nil, rows = picked }
end

local function AddTermsToList(listName, terms, ids)
    local items = HasList(listName) and Items(listName) or {}
    local have, added = {}, 0
    for i = 1, #items do have[items[i]] = true end
    for i = 1, #terms do
        local raw = S.toString(ADDON, terms[i])
        if not have[raw] then
            items[#items + 1], have[raw], added = raw, true, added + 1
            KnownIDs()[terms[i].searchString] = ids[i]
        end
    end
    S.create(ADDON, listName, items)
    ns.Print(sformat(L["LIST_SAVED_FMT"], added, listName))
end

-- An item row's auction search. Gear drops under a suffix too ("of the
-- Bear"): its name is searched open. A row named for one suffix is searched
-- by that name alone.
function ns.TermOf(row)
    local name = RowName(row)
    if not name then return nil end
    local _, _, _, equipLoc = C_Item.GetItemInfoInstant(row.itemID)
    local gear = equipLoc ~= nil and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE"
    local own = row.name
    if gear and type(own) == "string" and own ~= name and own:find(name, 1, true) then
        return { searchString = own, isExact = true }
    end
    return { searchString = name, isExact = not gear }
end

function ListSearch.Click(rows)
    if not S.ready then return end
    local picked, terms, ids = {}, {}, {}
    local n = ListSearch.Items(rows, picked)
    for i = 1, n do
        local term = ns.TermOf(picked[i])
        if term then
            terms[#terms + 1] = term
            ids[#terms] = picked[i].itemID
        end
    end
    if #terms == 0 then return end
    if ns.AtAuctionHouse() then return ns.SearchTerms(terms) end
    API.ShowDialog({
        text = L["DIALOG_NEW_LIST"], acceptText = L["DIALOG_CREATE"], hasEditBox = true,
        onAccept = function(value)
            value = value and strtrim(value) or ""
            if value ~= "" then AddTermsToList(value, terms, ids) end
        end,
    })
end

if API.RegisterListAction then
    API.RegisterListAction({ key = KEY, extension = KEY, label = ListSearch.Label, onClick = ListSearch.Click,
        tooltip = ListSearch.Tip })
end
