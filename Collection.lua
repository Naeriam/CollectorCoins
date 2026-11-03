local ADDON, ns = ...

local Coll = {}
ns.Collection = Coll

local DECOR = (Enum.HousingCatalogEntryType and Enum.HousingCatalogEntryType.Decor) or 1

-- Returns kind, id for collectible items (nil otherwise)
function Coll.Classify(itemID)
    if not itemID then return end

    local ok, mountID = pcall(C_MountJournal.GetMountFromItem, itemID)
    if ok and mountID then return "mount", mountID end

    local pet = { pcall(C_PetJournal.GetPetInfoByItemID, itemID) }
    if pet[1] and pet[14] then return "pet", pet[14] end -- 13th return = speciesID

    local okToy, toyItemID, toyName = pcall(C_ToyBox.GetToyInfo, itemID)
    if okToy and toyItemID and toyName then return "toy", itemID end

    if C_HousingCatalog and C_HousingCatalog.GetCatalogEntryInfoByItem then
        local okDecor, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByItem, itemID)
        if okDecor and info and info.recordID and (info.entryType == nil or info.entryType == DECOR) then
            return "decor", info.recordID
        end
    end
end

local function IsCollectedRaw(o)
    if o.kind == "mount" then
        return select(11, C_MountJournal.GetMountInfoByID(o.id)) and true or false
    elseif o.kind == "pet" then
        return (C_PetJournal.GetNumCollectedInfo(o.id) or 0) > 0
    elseif o.kind == "toy" then
        return PlayerHasToy(o.id) and true or false
    elseif o.kind == "decor" then
        local info = C_HousingCatalog.GetCatalogEntryInfoByRecordID(DECOR, o.id)
        if not info then return false end
        local owned = (info.totalNumStored or 0) + (info.totalNumPlaced or 0) + (info.remainingRedeemable or 0)
        return owned > 0
    end
    return false
end

function Coll.IsCollected(o)
    local ok, collected = pcall(IsCollectedRaw, o)
    return ok and collected
end

function Coll.Link(o)
    if o.itemID then
        local _, link = C_Item.GetItemInfo(o.itemID)
        if link then return link end
    end
    return o.name or (o.itemID and C_Item.GetItemNameByID(o.itemID))
end
