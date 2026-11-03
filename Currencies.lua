local ADDON, ns = ...

local C = {}
ns.Currencies = C

local MAX_CURRENCY_ID = 6000

-------------------------------------------------------------------------------
-- Reads the Currency tab (expanding collapsed headers temporarily) to learn
-- which expansion each currency belongs to, and stores this character's amounts.
-------------------------------------------------------------------------------
function C:ScanList()
    if self.scanning then return end
    self.scanning = true
    local db = ns.db
    local char = ns.CharDB()

    local expanded = {}
    local i = 1
    while i <= C_CurrencyInfo.GetCurrencyListSize() do
        local info = C_CurrencyInfo.GetCurrencyListInfo(i)
        if info and info.isHeader and not info.isHeaderExpanded then
            C_CurrencyInfo.ExpandCurrencyList(i, true)
            expanded[info.name] = (expanded[info.name] or 0) + 1
        end
        i = i + 1
    end

    local headers = {}
    for j = 1, C_CurrencyInfo.GetCurrencyListSize() do
        local info = C_CurrencyInfo.GetCurrencyListInfo(j)
        if info then
            local depth = info.currencyListDepth or 0
            if info.isHeader then
                headers[depth] = info.name
                for d = depth + 1, depth + 5 do headers[d] = nil end
            elseif info.currencyID then
                local exp
                for d = depth - 1, 0, -1 do
                    local h = headers[d]
                    if h and ns.expByName[h] then exp = ns.expByName[h]; break end
                end
                db.currencyExp[info.currencyID] = exp or db.currencyExp[info.currencyID] or -1
                char.currencies[info.currencyID] = info.quantity
            end
        end
    end

    -- Collapse again what we opened (backwards so indexes stay valid)
    for j = C_CurrencyInfo.GetCurrencyListSize(), 1, -1 do
        local info = C_CurrencyInfo.GetCurrencyListInfo(j)
        if info and info.isHeader and info.isHeaderExpanded and (expanded[info.name] or 0) > 0 then
            C_CurrencyInfo.ExpandCurrencyList(j, false)
            expanded[info.name] = expanded[info.name] - 1
        end
    end
    self.scanning = false
end

-------------------------------------------------------------------------------
-- Lookups to turn icons/names (from source texts and merchants) into IDs
-------------------------------------------------------------------------------
function C:BuildLookup()
    if self.byIcon then return end
    self.byIcon, self.byName, self.itemByIcon = {}, {}, {}
    local known = ns.db.currencyExp

    local function put(map, key, id)
        local cur = map[key]
        local isKnown = known[id] ~= nil
        -- Prefer currencies seen in the Currency tab, then the newest ID
        if not cur or (isKnown and not cur.known) or (isKnown == cur.known and id > cur.id) then
            map[key] = { id = id, known = isKnown }
        end
    end

    for id = 1, MAX_CURRENCY_ID do
        local info = C_CurrencyInfo.GetCurrencyInfo(id)
        if info and info.name and info.name ~= "" then
            if info.iconFileID then put(self.byIcon, info.iconFileID, id) end
            put(self.byName, info.name:lower(), id)
        end
    end
    for itemID in pairs(ns.db.costItems) do
        local icon = C_Item.GetItemIconByID(itemID)
        if icon then self.itemByIcon[icon] = itemID end
    end
end

function C:FromIcon(fileID)
    self:BuildLookup()
    local e = fileID and self.byIcon[fileID]
    return e and e.id
end

function C:FromName(name)
    self:BuildLookup()
    local e = name and self.byName[name:lower()]
    return e and e.id
end

function C:ItemFromIcon(fileID)
    self:BuildLookup()
    return fileID and self.itemByIcon[fileID]
end

-------------------------------------------------------------------------------
-- Totals
-- Each returns: total usable by the Warband, rows for the tooltip, mode
-------------------------------------------------------------------------------
local function OtherChars()
    local list = {}
    for key, char in pairs(ns.db.chars) do
        if key ~= ns.charKey then list[#list + 1] = { key = key, char = char } end
    end
    return list
end

function C:GetCurrencyTotal(id)
    local info = C_CurrencyInfo.GetCurrencyInfo(id)
    if not info then return 0, {}, "char" end
    local own = info.quantity or 0
    local rows = { { name = ns.charName, qty = own, eff = own, class = ns.CharDB().class } }
    local total = own

    if info.isAccountWide then
        return total, rows, "account"
    end

    local mode, pct = "char", 0
    if info.isAccountTransferable then
        mode = "transfer"
        pct = info.transferPercentage
        if not pct or pct <= 0 then pct = 100 end
    end

    local fromApi = false
    if mode == "transfer" and C_CurrencyInfo.IsAccountCharacterCurrencyDataReady() then
        local data = C_CurrencyInfo.FetchCurrencyDataFromAccountCharacters(id)
        if data and #data > 0 then
            fromApi = true
            local myGUID = UnitGUID("player")
            for _, d in ipairs(data) do
                if d.characterGUID ~= myGUID and (d.quantity or 0) > 0 then
                    local eff = math.floor(d.quantity * pct / 100)
                    total = total + eff
                    rows[#rows + 1] = { name = d.fullCharacterName or d.characterName, qty = d.quantity, eff = eff }
                end
            end
        end
    end

    if not fromApi then
        -- Saved snapshots: also used to show alts' amounts of non-transferable currencies
        for _, o in ipairs(OtherChars()) do
            local qty = o.char.currencies[id]
            if qty and qty > 0 then
                local eff = math.floor(qty * pct / 100)
                total = total + eff
                rows[#rows + 1] = { name = o.key, qty = qty, eff = eff, class = o.char.class }
            end
        end
    end
    return total, rows, mode, pct
end

function C:GetItemTotal(itemID)
    local own = C_Item.GetItemCount(itemID, true, false, true, true) or 0
    local rows = { { name = ns.charName, qty = own, eff = own, class = ns.CharDB().class } }
    local total = own
    for _, o in ipairs(OtherChars()) do
        local qty = o.char.items[itemID]
        if qty and qty > 0 then
            total = total + qty
            rows[#rows + 1] = { name = o.key, qty = qty, eff = qty, class = o.char.class }
        end
    end
    return total, rows, "item"
end

-- Gold of every character plus the Warband bank (gold moves freely, no tax)
function C:GetMoneyTotal()
    local own = GetMoney() or 0
    local rows = { { name = ns.charName, qty = own, eff = own, class = ns.CharDB().class } }
    local total = own
    for _, o in ipairs(OtherChars()) do
        local qty = o.char.money
        if qty and qty > 0 then
            total = total + qty
            rows[#rows + 1] = { name = o.key, qty = qty, eff = qty, class = o.char.class }
        end
    end
    local ok, bank = pcall(C_Bank.FetchDepositedMoney, Enum.BankType.Account)
    if ok and bank and bank > 0 then
        total = total + bank
        rows[#rows + 1] = { name = ns.L.WARBAND_BANK, qty = bank, eff = bank }
    end
    return total, rows, "money"
end

function C:SnapshotMoney()
    local char = ns.CharDB()
    if char then char.money = GetMoney() end
end

-- Bags + bank of this character (Warband bank excluded: it is counted once,
-- live, by whichever character is logged in)
function C:SnapshotItems()
    local char = ns.CharDB()
    if not char then return end
    for itemID in pairs(ns.db.costItems) do
        char.items[itemID] = C_Item.GetItemCount(itemID, true, false, true, false) or 0
    end
end
