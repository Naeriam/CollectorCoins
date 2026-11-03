local ADDON, ns = ...
local L = ns.L

-------------------------------------------------------------------------------
-- Reads the "source" text that the game shows in the Mount Journal, Pet
-- Journal and Housing Catalog ("Vendor: X / Zone: Y / Cost: 500 [icon]").
-- Blizzard updates these texts every patch, so new vendor collectibles from
-- any expansion show up without changing the addon.
-------------------------------------------------------------------------------
local S = { offers = {}, done = false, running = false, progress = 0 }
ns.Sources = S

local MAX_SPECIES_ID = 6000
local MAX_DECOR_ID = 60000
local DECOR_GIVE_UP = 5000 -- stop after this many empty IDs in a row
local DECOR = (Enum.HousingCatalogEntryType and Enum.HousingCatalogEntryType.Decor) or 1

local vendorLabels = {}
for _, label in ipairs({ BATTLE_PET_SOURCE_3, "Vendor" }) do
    if label then vendorLabels[label] = true end
end

local MONEY = { goldicon = 10000, silvericon = 100, coppericon = 1 }

-- Diagnostics for /ccoins debug
S.stats = { currency = 0, item = 0, tex = 0, money = 0, unresolved = {} }

-- Texture path -> fileID. GetFileIDFromPath is not always available, so fall
-- back to loading the path into a hidden texture and asking for its fileID.
local probe = UIParent:CreateTexture(nil, "BACKGROUND")
probe:Hide()
local fileIDCache = {}
local function ResolveFileID(path)
    local n = tonumber(path)
    if n then return n end
    local key = path:lower()
    if fileIDCache[key] ~= nil then return fileIDCache[key] or nil end
    local id = GetFileIDFromPath and GetFileIDFromPath(path)
    if not id then
        probe:SetTexture(nil)
        probe:SetTexture(path)
        id = probe.GetTextureFileID and probe:GetTextureFileID()
        if not id then id = tonumber(probe:GetTexture()) end
    end
    fileIDCache[key] = id or false
    return id
end

local function ParseCosts(line, costs)
    -- Costs written as currency links: "500 |Hcurrency:1792|h[Honor]|h"
    for num, id in line:gmatch("([%d%.,]+)%s*|Hcurrency:(%d+)") do
        local amount = tonumber((num:gsub("[^%d]", "")))
        if amount then
            costs[#costs + 1] = { currency = tonumber(id), amount = amount }
            S.stats.currency = S.stats.currency + 1
        end
    end
    -- Costs written as icons: "500 |Tinterface\icons\x.blp:0|t"
    for num, tex in line:gmatch("([%d%.,]+)%s*|T([^|]+)|t") do
        local amount = tonumber((num:gsub("[^%d]", "")))
        local path = tex:match("^([^:]+)")
        if amount and path then
            local lower = path:lower()
            local money
            for key, mult in pairs(MONEY) do
                if lower:find(key, 1, true) then money = amount * mult end
            end
            if money then
                costs.money = (costs.money or 0) + money
                S.stats.money = S.stats.money + 1
            else
                local fileID = ResolveFileID(path)
                local currencyID = ns.Currencies:FromIcon(fileID)
                local itemID = not currencyID and ns.Currencies:ItemFromIcon(fileID)
                if currencyID then
                    costs[#costs + 1] = { currency = currencyID, amount = amount }
                    S.stats.currency = S.stats.currency + 1
                elseif itemID then
                    costs[#costs + 1] = { item = itemID, amount = amount }
                    S.stats.item = S.stats.item + 1
                else
                    costs[#costs + 1] = { tex = fileID or path, amount = amount }
                    S.stats.tex = S.stats.tex + 1
                    local u = S.stats.unresolved
                    if #u < 5 then u[#u + 1] = path .. " -> " .. tostring(fileID) end
                end
            end
        end
    end
end

-- Returns { vendor, zone, costs } for the first vendor block that has a price
function S.Parse(text)
    if not text or text == "" then return end
    local raw = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|n", "\n")
    local block, found
    for line in (raw .. "\n"):gmatch("(.-)\n") do
        local label, rest = line:match("^%s*([^:|]-)%s*:%s*(.*)$")
        if label and vendorLabels[label] then
            if block and (#block.costs > 0 or block.costs.money) then found = block; break end
            block = { vendor = strtrim(rest), costs = {} }
        elseif block then
            if line:find("|T", 1, true) then
                ParseCosts(line, block.costs)
            elseif label and not block.zone and rest ~= "" then
                block.zone = strtrim(rest)
            end
        end
    end
    found = found or block
    if found and (#found.costs > 0 or found.costs.money) then return found end
end

local function Add(kind, id, name, icon, itemID, block)
    S.offers[kind .. ":" .. id] = {
        kind = kind, id = id, name = name, icon = icon, itemID = itemID,
        vendor = block.vendor, zone = block.zone, costs = block.costs,
        source = "journal",
    }
end

local function ScanAll()
    local yield = coroutine.yield

    -- Mounts
    local mountIDs = C_MountJournal.GetMountIDs()
    for n, mountID in ipairs(mountIDs) do
        local name, _, icon, _, _, _, _, _, _, hideOnChar = C_MountJournal.GetMountInfoByID(mountID)
        if name and not hideOnChar then
            local _, _, source = C_MountJournal.GetMountInfoExtraByID(mountID)
            local block = S.Parse(source)
            if block then Add("mount", mountID, name, icon, nil, block) end
        end
        if n % 50 == 0 then yield(0.3 * n / #mountIDs) end
    end

    -- Pets (there is no list of all species, so walk the IDs)
    for speciesID = 1, MAX_SPECIES_ID do
        local name, icon, _, _, source = C_PetJournal.GetPetInfoBySpeciesID(speciesID)
        if name and name ~= "" then
            local block = S.Parse(source)
            if block then Add("pet", speciesID, name, icon, nil, block) end
        end
        if speciesID % 200 == 0 then yield(0.3 + 0.3 * speciesID / MAX_SPECIES_ID) end
    end

    -- Housing decor
    if C_HousingCatalog and C_HousingCatalog.GetCatalogEntryInfoByRecordID then
        local misses, foundAny = 0, false
        for recordID = 1, MAX_DECOR_ID do
            local ok, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByRecordID, DECOR, recordID)
            if ok and info and info.name then
                foundAny, misses = true, 0
                local block = S.Parse(info.sourceText)
                if block then Add("decor", recordID, info.name, info.iconTexture, info.itemID, block) end
            else
                misses = misses + 1
                if foundAny and misses > DECOR_GIVE_UP then break end
            end
            if recordID % 500 == 0 then yield(0.6 + 0.25 * recordID / MAX_DECOR_ID) end
        end
    end

    -- AllTheThings vendor data (exact NPC and prices; overrides the journal texts)
    local data = ns.ATTData or {}
    local faction = ({ Horde = 1, Alliance = 2 })[UnitFactionGroup("player") or ""] or 0
    for n, row in ipairs(data) do
        local ok, err = pcall(S.AddATTRow, row, faction)
        if not ok then geterrorhandler()(err) end
        if n % 200 == 0 then yield(0.85 + 0.15 * n / #data) end
    end
    ns.Currencies:SnapshotItems() -- ATT adds bag items used as currency
end

-- Row: kind, id, itemID, npcID, mapID, { {"c"|"i", id, amount} }, copper, faction, needsRep
function S.AddATTRow(row, faction)
    local kind, id, itemID, npcID, mapID, list, copper, rowFaction, needsRep = unpack(row)
    local okind, oid, name, icon, _
    if kind == "m" then
        okind = "mount"
        oid = C_MountJournal.GetMountFromSpell(id) or (itemID > 0 and C_MountJournal.GetMountFromItem(itemID)) or nil
        if oid then name, _, icon = C_MountJournal.GetMountInfoByID(oid) end
    elseif kind == "p" then
        okind, oid = "pet", id
        name, icon = C_PetJournal.GetPetInfoBySpeciesID(id)
    elseif kind == "t" then
        -- Toy names may not be cached yet: the item link is used later
        okind, oid, itemID = "toy", id, id
        name = C_Item.GetItemNameByID(id) or false
        icon = C_Item.GetItemIconByID(id)
        if not name then C_Item.RequestLoadItemDataByID(id) end
    elseif kind == "d" then
        okind = "decor"
        if itemID > 0 then
            local ok, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByItem, itemID)
            if ok and info then oid, name, icon = info.recordID or id, info.name, info.iconTexture end
        end
    end
    if not oid or name == nil then return end -- not in this client (yet)
    if name == false then name = nil end

    local key = okind .. ":" .. oid
    local prev = S.offers[key]
    -- Same collectible sold by a Horde and an Alliance vendor: keep this character's side
    if prev and prev.source == "att" and rowFaction ~= 0 and rowFaction ~= faction then return end

    local costs = {}
    for _, c in ipairs(list) do
        if c[1] == "c" then
            costs[#costs + 1] = { currency = c[2], amount = c[3] }
        else
            costs[#costs + 1] = { item = c[2], amount = c[3] }
            ns.db.costItems[c[2]] = true
        end
    end
    if copper > 0 then costs.money = copper end

    S.offers[key] = {
        kind = okind, id = oid, name = name, icon = icon, itemID = itemID > 0 and itemID or nil,
        npcID = npcID, mapID = mapID > 0 and mapID or nil, faction = rowFaction, needsRep = needsRep == 1,
        costs = costs, source = "att",
    }
end

-------------------------------------------------------------------------------
-- NPC names: asked to the game through a creature tooltip (as ATT does) and
-- cached per language. Returns nil while the game is still loading the data.
-------------------------------------------------------------------------------
function ns.NPCName(npcID)
    if not npcID then return end
    local locale = GetLocale()
    ns.db.npcNames[locale] = ns.db.npcNames[locale] or {}
    local cache = ns.db.npcNames[locale]
    if cache[npcID] then return cache[npcID] end

    local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink(("unit:Creature-0-0-0-0-%d-0000000000"):format(npcID))
    local line = data and data.lines and data.lines[1]
    local title = line and line.leftText
    if title and not (issecretvalue and issecretvalue(title)) and title ~= "" and title ~= RETRIEVING_DATA then
        cache[npcID] = title
        return title
    end
    ns.namesPending = true
end

function ns.MapName(mapID)
    local info = mapID and C_Map.GetMapInfo(mapID)
    return info and info.name
end

-- Runs the scan spread over several frames to avoid freezing the game
function S:Start(onProgress, onDone)
    if self.done then onDone(); return end
    self.onProgress, self.onDone = onProgress, onDone
    if self.running then return end
    self.running = true
    wipe(self.offers)
    self.stats = { currency = 0, item = 0, tex = 0, money = 0, unresolved = {} }
    ns.Currencies:BuildLookup()

    local co = coroutine.create(ScanAll)
    local ticker
    ticker = C_Timer.NewTicker(0.01, function()
        local ok, progress = coroutine.resume(co)
        if not ok then
            ticker:Cancel()
            self.running = false
            geterrorhandler()(progress)
        elseif coroutine.status(co) == "dead" then
            ticker:Cancel()
            self.running, self.done = false, true
            if self.onDone then self.onDone() end
        elseif self.onProgress then
            self.onProgress(progress or 0)
        end
    end)
end

function S:Reset()
    self.done = false
    ns.Currencies.byIcon = nil
end

-------------------------------------------------------------------------------
-- /ccoins dump: saves raw source texts so the parser can be checked/improved
-------------------------------------------------------------------------------
function S:Dump()
    local out = { locale = GetLocale(), vendorLabel = BATTLE_PET_SOURCE_3, mounts = {}, pets = {}, decor = {}, parsed = 0 }
    for _, mountID in ipairs(C_MountJournal.GetMountIDs()) do
        local name, _, _, _, _, sourceType = C_MountJournal.GetMountInfoByID(mountID)
        local _, _, source = C_MountJournal.GetMountInfoExtraByID(mountID)
        if sourceType == 3 and #out.mounts < 60 then
            out.mounts[#out.mounts + 1] = { id = mountID, name = name, source = source, parsed = S.Parse(source) }
        end
    end
    for speciesID = 1, MAX_SPECIES_ID do
        local name, _, _, _, source = C_PetJournal.GetPetInfoBySpeciesID(speciesID)
        if source and vendorLabels[BATTLE_PET_SOURCE_3] and source:find(BATTLE_PET_SOURCE_3, 1, true) and #out.pets < 40 then
            out.pets[#out.pets + 1] = { id = speciesID, name = name, source = source, parsed = S.Parse(source) }
        end
    end
    for recordID = 1, 3000 do
        local ok, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByRecordID, DECOR, recordID)
        if ok and info and info.sourceText and info.sourceText ~= "" and #out.decor < 40 then
            out.decor[#out.decor + 1] = { id = recordID, name = info.name, source = info.sourceText, parsed = S.Parse(info.sourceText) }
        end
    end
    for _ in pairs(S.offers) do out.parsed = out.parsed + 1 end
    ns.db.debug = out
    ns.Print(L.DUMP_DONE)
end

-------------------------------------------------------------------------------
-- /ccoins debug: summary in chat, no /reload needed
-------------------------------------------------------------------------------
function S:Debug()
    local P = ns.Print
    P(("locale=%s  vendorLabel=%s  GetFileIDFromPath=%s  scanDone=%s"):format(
        GetLocale(), tostring(BATTLE_PET_SOURCE_3), tostring(GetFileIDFromPath ~= nil), tostring(self.done)))
    local byKind = {}
    for _, o in pairs(self.offers) do byKind[o.kind] = (byKind[o.kind] or 0) + 1 end
    local learned = 0
    for _ in pairs(ns.db.learned) do learned = learned + 1 end
    P(("journal: mounts=%d pets=%d decor=%d  |  learned at vendors=%d"):format(
        byKind.mount or 0, byKind.pet or 0, byKind.decor or 0, learned))
    local st = self.stats
    P(("costs: currency=%d item=%d gold=%d unknown=%d"):format(st.currency, st.item, st.money, st.tex))
    for _, u in ipairs(st.unresolved) do P("  unknown icon: " .. u:gsub("|", "||")) end
    local known, other = 0, 0
    for _, exp in pairs(ns.db.currencyExp) do
        if exp >= 0 then known = known + 1 else other = other + 1 end
    end
    P(("currency tab: %d by expansion, %d other"):format(known, other))
    -- One raw vendor text, to see its exact format
    for _, mountID in ipairs(C_MountJournal.GetMountIDs()) do
        local _, _, _, _, _, sourceType = C_MountJournal.GetMountInfoByID(mountID)
        local _, _, source = C_MountJournal.GetMountInfoExtraByID(mountID)
        if sourceType == 3 and source and source:find("|T", 1, true) and not source:find("GoldIcon", 1, true) then
            P("sample: " .. source:gsub("|", "||"))
            break
        end
    end
end
