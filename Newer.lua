-- Parts of this version that wait for a newer EasyFind: one chat line a
-- login names every extension that has some. The extensions share one
-- global, so several say it once. Nothing after a reload.
local ADDON, own = ...
if own.tooOld then return end

local WAIT = 8               -- seconds after the login
local FALLBACK = "Update EasyFind to %s or later for the newest features of %s."

-- "5.9.0" is older than "5.17.0"; a version it cannot read never is.
local function Older(have, want)
    local h = { tostring(have):match("^(%d+)%.(%d+)%.(%d+)") }
    local w = { tostring(want):match("^(%d+)%.(%d+)%.(%d+)") }
    if not (h[1] and w[1]) then return false end
    for i = 1, 3 do
        local a, b = tonumber(h[i]), tonumber(w[i])
        if a ~= b then return a < b end
    end
    return false
end

-- The line, once a session, naming every extension that has asked by then.
local function Tell(need)
    need.pending = nil
    if need.told or #need.names == 0 then return end
    need.told = true
    print("|cff66ccffEasyFind:|r " .. need.fmt:format(need.version, table.concat(need.names, ", ")))
end

-- WAIT seconds after the login; at once when asked later than that.
local function Soon(need)
    if need.told or need.pending or not need.login or #need.names == 0 then return end
    need.pending = true
    C_Timer.After(math.max(0, WAIT - (GetTime() - need.login)), function() Tell(need) end)
end

-- Every extension's copy of this file shares one table. The first copy
-- loaded hears the one event that says whether the session begins with a
-- login (never after a reload). Loaded later than that, it cannot know.
local need = EasyFindNewerNeeded
if not need then
    need = { names = {} }
    EasyFindNewerNeeded = need
    if IsLoggedIn() then
        need.login = false
    else
        local frame = CreateFrame("Frame")
        frame:RegisterEvent("PLAYER_ENTERING_WORLD")
        frame:SetScript("OnEvent", function(self, _, initialLogin)
            self:UnregisterAllEvents()
            need.login = initialLogin and GetTime() or false
            Soon(need)
        end)
    end
end

-- version: the EasyFind release that carries what this extension's new
-- parts need. Called only where a part is held back by the EasyFind
-- installed and would be there otherwise.
function own.NeedsNewer(version)
    need.fmt = need.fmt or (own.L and rawget(own.L, "NEWER_EASYFIND_FMT")) or FALLBACK
    local title = (C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata)(ADDON, "Title") or ADDON
    for i = 1, #need.names do
        if need.names[i] == title then return end
    end
    need.names[#need.names + 1] = title
    if not need.version or Older(need.version, version) then need.version = version end
    Soon(need)
end
