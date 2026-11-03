local ADDON, ns = ...
local L = ns.L

-------------------------------------------------------------------------------
-- When a vendor window opens, remember every mount/pet/toy/decor it sells and
-- its exact price. This fills the gaps of the journal texts (toys, item costs)
-- and keeps the data right after patches.
-------------------------------------------------------------------------------
local M = {}
ns.Merchant = M

local function ReadCosts(index)
    local costs = {}
    local info = C_MerchantFrame.GetItemInfo(index)
    if info and info.price and info.price > 0 then costs.money = info.price end

    for c = 1, (GetMerchantItemCostInfo(index) or 0) do
        local texture, value, link, currencyName = GetMerchantItemCostItem(index, c)
        if value and value > 0 then
            local currencyID = link and tonumber(link:match("currency:(%d+)"))
            local itemID = link and tonumber(link:match("item:(%d+)"))
            if not currencyID and not itemID then
                currencyID = ns.Currencies:FromName(currencyName) or ns.Currencies:FromIcon(texture)
            end
            if currencyID then
                costs[#costs + 1] = { currency = currencyID, amount = value }
            elseif itemID then
                costs[#costs + 1] = { item = itemID, amount = value }
                if not ns.db.costItems[itemID] then
                    ns.db.costItems[itemID] = true
                    ns.Currencies.byIcon = nil -- rebuild icon lookups with the new item
                end
            else
                costs[#costs + 1] = { tex = texture, amount = value }
            end
        end
    end
    return costs, info
end

function M:Scan(announce)
    local numItems = GetMerchantNumItems()
    if not numItems or numItems == 0 or not ns.db then return end

    local guid = UnitGUID("npc")
    local npcID = guid and tonumber((select(6, strsplit("-", guid))))
    local vendor = UnitName("npc")
    local mapID = C_Map.GetBestMapForUnit("player")
    local mapInfo = mapID and C_Map.GetMapInfo(mapID)

    local count = 0
    for i = 1, numItems do
        local ok, err = pcall(function()
            local itemID = GetMerchantItemID(i)
            local kind, id = ns.Collection.Classify(itemID)
            if not kind then return end
            local costs, info = ReadCosts(i)
            ns.db.learned[kind .. ":" .. id] = {
                kind = kind, id = id, itemID = itemID,
                name = (info and info.name) or C_Item.GetItemNameByID(itemID),
                icon = info and info.texture,
                vendor = vendor, npcID = npcID, zone = mapInfo and mapInfo.name,
                costs = costs, source = "merchant", seen = time(),
            }
            count = count + 1
        end)
        if not ok then geterrorhandler()(err) end
    end

    if announce and count > 0 then ns.Print(L.LEARNED:format(count, vendor or "?")) end
    ns.RefreshUI()
end
