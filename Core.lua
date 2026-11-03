local ADDON, ns = ...
local L = ns.L

-------------------------------------------------------------------------------
-- Saved data (account-wide):
--   chars[Name-Realm]   = { class, money, currencies = {[id]=qty}, items = {[itemID]=count} }
--   currencyExp[id]     = expansion index from the Currency tab headers (-1 = other)
--   costItems[itemID]   = true for bag items used as currency by some vendor
--   learned[kind:id]    = collectibles seen at vendors (same format as Data\Vendors.lua)
--   settings            = UI state
-------------------------------------------------------------------------------
local defaults = {
    chars = {},
    currencyExp = {},
    costItems = {},
    learned = {},
    npcNames = {},
    settings = { filter = "all", collapsed = {}, minimap = { angle = 225, hide = false } },
}

local function ApplyDefaults(db, def)
    for k, v in pairs(def) do
        if db[k] == nil then
            db[k] = type(v) == "table" and {} or v
            if type(v) == "table" then ApplyDefaults(db[k], v) end
        elseif type(v) == "table" and type(db[k]) == "table" then
            ApplyDefaults(db[k], v)
        end
    end
end

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cFF33CCFF[Collector Coins]|r " .. tostring(msg))
end

function ns.CharDB()
    return ns.db.chars[ns.charKey]
end

-- Localized expansion names (EXPANSION_NAME0 = Classic ... ) -> index
ns.expByName = {}
for i = 0, 30 do
    local name = _G["EXPANSION_NAME" .. i]
    if name then ns.expByName[name] = i end
end

function ns.ExpansionName(index)
    if not index or index < 0 then return L.OTHER end
    return _G["EXPANSION_NAME" .. index] or L.OTHER
end

-- Runs fn at most once per `delay` seconds, coalescing bursts of events
local pending = {}
function ns.Throttle(key, delay, fn)
    if pending[key] then return end
    pending[key] = true
    C_Timer.After(delay, function()
        pending[key] = nil
        fn()
    end)
end

function ns.RefreshUI()
    if ns.UI and ns.UI:IsShown() then
        ns.Throttle("ui", 0.3, function() ns.UI:Refresh() end)
    end
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------
local frame = CreateFrame("Frame")
local handlers = {}

handlers.ADDON_LOADED = function(name)
    if name ~= ADDON then return end
    CollectorCoinsDB = CollectorCoinsDB or {}
    ApplyDefaults(CollectorCoinsDB, defaults)
    ns.db = CollectorCoinsDB
    ns.Minimap:Init()
    ns.Print(ns.L.LOADED)
end

handlers.PLAYER_ENTERING_WORLD = function(isLogin, isReload)
    local name, realm = UnitFullName("player")
    realm = realm or GetNormalizedRealmName() or ""
    ns.charName = name
    ns.charKey = name .. "-" .. realm
    local char = ns.db.chars[ns.charKey] or { currencies = {}, items = {} }
    char.class = select(2, UnitClass("player"))
    ns.db.chars[ns.charKey] = char

    if isLogin or isReload then
        ns.Currencies:ScanList()
        ns.Currencies:SnapshotItems()
        ns.Currencies:SnapshotMoney()
        C_CurrencyInfo.RequestCurrencyDataForAccountCharacters()
    end
end

handlers.ACCOUNT_CHARACTER_CURRENCY_DATA_RECEIVED = function()
    ns.RefreshUI()
end

handlers.CURRENCY_DISPLAY_UPDATE = function(currencyID)
    if ns.charKey and currencyID then
        local info = C_CurrencyInfo.GetCurrencyInfo(currencyID)
        if info then ns.CharDB().currencies[currencyID] = info.quantity end
    end
    ns.RefreshUI()
end

handlers.BAG_UPDATE_DELAYED = function()
    ns.Throttle("bags", 2, function() ns.Currencies:SnapshotItems() end)
    ns.RefreshUI()
end

handlers.PLAYER_MONEY = function()
    ns.Currencies:SnapshotMoney()
    ns.RefreshUI()
end

handlers.ACCOUNT_MONEY = ns.RefreshUI -- Warband bank gold changed

handlers.PLAYER_LOGOUT = function()
    if ns.charKey then
        ns.Currencies:SnapshotItems()
        ns.Currencies:SnapshotMoney()
    end
end

handlers.MERCHANT_SHOW = function()
    ns.Merchant:Scan(true)
end

handlers.MERCHANT_UPDATE = function()
    -- Item data may arrive after the window opens
    ns.Throttle("merchant", 1, function() ns.Merchant:Scan(false) end)
end

handlers.NEW_MOUNT_ADDED = ns.RefreshUI
handlers.NEW_PET_ADDED = ns.RefreshUI
handlers.NEW_TOY_ADDED = ns.RefreshUI
handlers.HOUSING_STORAGE_UPDATED = ns.RefreshUI

frame:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
for event in pairs(handlers) do
    -- pcall: an event renamed in a future patch must not break the addon
    if not pcall(frame.RegisterEvent, frame, event) then handlers[event] = nil end
end

-------------------------------------------------------------------------------
-- Slash commands and addon compartment
-------------------------------------------------------------------------------
SLASH_COLLECTORCOINS1 = "/ccoins"
SLASH_COLLECTORCOINS2 = "/collectorcoins"
SlashCmdList.COLLECTORCOINS = function(msg)
    msg = strtrim(msg or ""):lower()
    if msg == "debug" then
        ns.Sources:Debug()
    elseif msg == "minimap" then
        ns.Minimap:ToggleHidden()
    elseif msg == "dump" then
        ns.Sources:Dump()
    elseif msg == "rescan" then
        ns.Sources:Reset()
        ns.UI:Toggle(true)
    else
        ns.UI:Toggle()
    end
end

function CollectorCoins_OnCompartmentClick()
    ns.UI:Toggle()
end
