local ADDON, ns = ...

-------------------------------------------------------------------------------
-- Builds what the window shows for a filter ("all" or one kind):
--   { { exp = index, name = "Midnight", buckets = {
--         { key, currency | item | tex, name, icon, have, need, rows, mode, pct,
--           vendors = { { name, zone, missing = {offers}, byKind = {mount = 2} } } } } } }
-- A bucket is one currency; `need` is what the missing items of the filter cost.
-------------------------------------------------------------------------------
local Model = {}
ns.Model = Model

function Model.AllOffers()
    local all = {}
    for key, o in pairs(ns.SeedOffers) do all[key] = o end
    for key, o in pairs(ns.Sources.offers) do all[key] = o end
    for key, o in pairs(ns.db.learned) do all[key] = o end -- seen at the vendor wins
    return all
end

ns.GOLD_EXP = -2 -- gold gets its own group, shown last

-- Costs of an offer as a list; gold (stored as costs.money, in copper) included
local function Costs(o)
    local list = {}
    for _, cost in ipairs(o.costs or {}) do list[#list + 1] = cost end
    if o.costs and o.costs.money and o.costs.money > 0 then
        list[#list + 1] = { money = true, amount = o.costs.money }
    end
    return list
end

local function CostKey(cost)
    if cost.money then return "money" end
    if cost.currency then return "c" .. cost.currency end
    if cost.item then return "i" .. cost.item end
    if cost.tex then return "t" .. tostring(cost.tex) end
end

local function NewBucket(cost)
    local b = { key = CostKey(cost), need = 0, vendors = {}, vendorList = {} }
    if cost.money then
        b.money = true
        b.name = ns.L.GOLD
        b.icon = "Interface\\MoneyFrame\\UI-GoldIcon"
        b.have, b.rows, b.mode = ns.Currencies:GetMoneyTotal()
        b.exp = ns.GOLD_EXP
    elseif cost.currency then
        b.currency = cost.currency
        local info = C_CurrencyInfo.GetCurrencyInfo(cost.currency)
        b.name = info and info.name or ns.L.UNKNOWN_CURRENCY
        b.icon = info and info.iconFileID
        b.have, b.rows, b.mode, b.pct = ns.Currencies:GetCurrencyTotal(cost.currency)
        b.exp = ns.db.currencyExp[cost.currency] or -1
    elseif cost.item then
        b.item = cost.item
        b.name = C_Item.GetItemNameByID(cost.item) or ("item:" .. cost.item)
        b.icon = C_Item.GetItemIconByID(cost.item)
        b.have, b.rows, b.mode = ns.Currencies:GetItemTotal(cost.item)
        b.exp = select(15, C_Item.GetItemInfo(cost.item)) or -1
    else
        b.tex = cost.tex
        b.name = ns.L.UNKNOWN_CURRENCY .. " (" .. (tostring(cost.tex):match("([^/\\]+)$") or "?") .. ")"
        b.icon = cost.tex
        b.have, b.rows, b.mode = 0, {}, "unknown"
        b.exp = -1
    end
    return b
end

function Model.Build(filter)
    local buckets = {}
    local missingTotal = 0

    for _, o in pairs(Model.AllOffers()) do
        local costs = Costs(o)
        if (filter == "all" or filter == o.kind) and #costs > 0
            and not ns.Collection.IsCollected(o) then
            missingTotal = missingTotal + 1
            for _, cost in ipairs(costs) do
                local key = CostKey(cost)
                local b = buckets[key]
                if not b then b = NewBucket(cost); buckets[key] = b end
                b.need = b.need + cost.amount

                local vkey = o.npcID or o.vendor or "?"
                local v = b.vendors[vkey]
                if not v then
                    local name = o.vendor or ns.NPCName(o.npcID)
                        or (o.npcID and ns.L.NPC_LOADING:format(o.npcID)) or ns.L.UNKNOWN_VENDOR
                    v = { name = name, zone = o.zone or ns.MapName(o.mapID), missing = {}, byKind = {} }
                    b.vendors[vkey] = v
                    b.vendorList[#b.vendorList + 1] = v
                end
                v.missing[#v.missing + 1] = { offer = o, amount = cost.amount }
                v.byKind[o.kind] = (v.byKind[o.kind] or 0) + 1
            end
        end
    end

    -- Group by expansion, newest first, "other" last
    local groups, byExp = {}, {}
    for _, b in pairs(buckets) do
        local g = byExp[b.exp]
        if not g then
            g = { exp = b.exp, name = b.money and ns.L.GOLD or ns.ExpansionName(b.exp), buckets = {} }
            byExp[b.exp] = g
            groups[#groups + 1] = g
        end
        g.buckets[#g.buckets + 1] = b
        table.sort(b.vendorList, function(x, y) return x.name < y.name end)
    end
    table.sort(groups, function(x, y)
        return x.exp > y.exp -- newest expansion first, then other (-1), then gold (-2)
    end)
    for _, g in ipairs(groups) do
        table.sort(g.buckets, function(x, y) return x.name < y.name end)
    end
    return groups, missingTotal
end
