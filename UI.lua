local ADDON, ns = ...
local L = ns.L

local WIDTH, HEIGHT, LINE_HEIGHT = 620, 560, 20
local FILTERS = { "all", "mount", "pet", "toy", "decor" }
local CHECK = "|A:common-icon-checkmark:14:14|a"
local CROSS = "|A:common-icon-redx:14:14|a"

local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"

local function Num(n) return BreakUpLargeNumbers(n or 0) end

-- Amounts of a bucket: gold is stored in copper and shown in whole gold
local function Amount(b, n)
    if b.money then return Num(math.floor((n or 0) / 10000)) end
    return Num(n)
end

local function ClassColored(name, class)
    local color = class and RAID_CLASS_COLORS[class]
    return color and color:WrapTextInColorCode(name) or name
end

local function KindSummary(byKind)
    local parts = {}
    for _, kind in ipairs(FILTERS) do
        if byKind[kind] then parts[#parts + 1] = byKind[kind] .. " " .. L[kind]:lower() end
    end
    return table.concat(parts, ", ")
end

-------------------------------------------------------------------------------
-- Window
-------------------------------------------------------------------------------
local frame = CreateFrame("Frame", "CollectorCoinsFrame", UIParent, "BasicFrameTemplateWithInset")
frame:SetSize(WIDTH, HEIGHT)
frame:SetPoint("CENTER")
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:SetFrameStrata("HIGH")
frame:Hide()
tinsert(UISpecialFrames, "CollectorCoinsFrame") -- close with Escape
ns.UI = frame

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
title:SetPoint("TOP", 0, -5)
title:SetText(L.TITLE)

-- Filter buttons
frame.filterButtons = {}
for i, kind in ipairs(FILTERS) do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(100, 22)
    b:SetPoint("TOPLEFT", 14 + (i - 1) * 106, -30)
    b:SetText(kind == "all" and L.ALL or L[kind])
    b:SetScript("OnClick", function()
        ns.db.settings.filter = kind
        frame:Refresh()
    end)
    frame.filterButtons[kind] = b
end

local status = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
status:SetPoint("BOTTOMLEFT", 14, 10)
status:SetPoint("BOTTOMRIGHT", -14, 10)
status:SetJustifyH("LEFT")

-- Credit to AllTheThings in the bottom-right corner, with a thank-you tooltip
local credit = CreateFrame("Button", nil, frame)
credit:SetPoint("BOTTOMRIGHT", -14, 6)
credit:SetSize(10, 18)
local creditText = credit:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
creditText:SetPoint("RIGHT")
creditText:SetText(L.ATT_CREDIT)
credit:SetWidth(creditText:GetStringWidth() + 4)
credit:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
    GameTooltip:AddLine("AllTheThings", 1, 0.82, 0)
    GameTooltip:AddLine(L.ATT_THANKS:format(ns.ATTVersion or "?"), 1, 1, 1, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.ATT_RECOMMEND, 0.4, 1, 0.4, true)
    GameTooltip:Show()
    creditText:SetFontObject("GameFontHighlightSmall")
end)
credit:SetScript("OnLeave", function()
    GameTooltip:Hide()
    creditText:SetFontObject("GameFontDisableSmall")
end)
status:SetPoint("BOTTOMRIGHT", credit, "BOTTOMLEFT", -8, 4)

local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", 12, -60)
scroll:SetPoint("BOTTOMRIGHT", -32, 28)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(WIDTH - 50, 1)
scroll:SetScrollChild(content)

-------------------------------------------------------------------------------
-- Lines (reused between refreshes)
-------------------------------------------------------------------------------
local lines = {}

local function OnLineEnter(line)
    if line.tooltip then
        GameTooltip:SetOwner(line, "ANCHOR_RIGHT")
        line.tooltip(GameTooltip)
        GameTooltip:Show()
    end
end

local function GetLine(i)
    local line = lines[i]
    if not line then
        line = CreateFrame("Button", nil, content)
        line:SetHeight(LINE_HEIGHT)
        line:SetPoint("TOPLEFT", 0, -(i - 1) * LINE_HEIGHT)
        line:SetPoint("RIGHT")
        line.icon = line:CreateTexture(nil, "ARTWORK")
        line.icon:SetSize(16, 16)
        line.left = line:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        line.left:SetJustifyH("LEFT")
        line.left:SetWordWrap(false)
        line.right = line:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        line.right:SetPoint("RIGHT", -4, 0)
        line.right:SetJustifyH("RIGHT")
        line.left:SetPoint("RIGHT", line.right, "LEFT", -8, 0)
        line:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        line:SetScript("OnEnter", OnLineEnter)
        line:SetScript("OnLeave", GameTooltip_Hide)
        lines[i] = line
    end
    line.tooltip, line.onClick = nil, nil
    line:SetScript("OnClick", function(self) if self.onClick then self.onClick() end end)
    line:Show()
    return line
end

local function SetupLine(line, indent, icon, left, right, font)
    line.icon:ClearAllPoints()
    line.icon:SetPoint("LEFT", indent, 0)
    line.left:ClearAllPoints()
    line.left:SetPoint("RIGHT", line.right, "LEFT", -8, 0)
    if icon then
        line.icon:SetTexture(icon)
        line.icon:Show()
        line.left:SetPoint("LEFT", line.icon, "RIGHT", 4, 0)
    else
        line.icon:Hide()
        line.left:SetPoint("LEFT", indent, 0)
    end
    line.left:SetFontObject(font or "GameFontHighlight")
    line.left:SetText(left)
    line.right:SetText(right or "")
end

-------------------------------------------------------------------------------
-- Tooltips
-------------------------------------------------------------------------------
local function BucketTooltip(b)
    return function(tt)
        if b.money then tt:SetText(L.GOLD)
        elseif b.currency then tt:SetCurrencyByID(b.currency)
        elseif b.item then tt:SetItemByID(b.item)
        else tt:SetText(b.name) end
        tt:AddLine(" ")
        if b.mode == "account" then tt:AddLine(L.MODE_ACCOUNT, 0.6, 0.8, 1, true)
        elseif b.mode == "transfer" then tt:AddLine(L.MODE_TRANSFER:format(b.pct or 100), 0.6, 0.8, 1, true)
        elseif b.mode == "char" then tt:AddLine(L.MODE_CHAR, 1, 0.5, 0.3, true)
        elseif b.mode == "money" then tt:AddLine(L.MODE_MONEY, 0.6, 0.8, 1, true); tt:AddLine(L.ALT_NOTE_MONEY, 0.6, 0.6, 0.6, true)
        elseif b.mode == "item" then tt:AddLine(L.MODE_ITEM, 0.6, 0.8, 1, true); tt:AddLine(L.ALT_NOTE, 0.6, 0.6, 0.6, true) end
        for _, r in ipairs(b.rows or {}) do
            local right = Amount(b, r.qty)
            if r.eff ~= r.qty then right = right .. " → " .. Amount(b, r.eff) end
            tt:AddDoubleLine(ClassColored(r.name or "?", r.class), right, 1, 1, 1, 1, 1, 1)
        end
    end
end

local function VendorTooltip(v, b)
    return function(tt)
        tt:SetText(v.name)
        if v.zone then tt:AddLine(v.zone, 0.7, 0.7, 0.7) end
        tt:AddLine(" ")
        table.sort(v.missing, function(x, y) return (x.offer.name or "") < (y.offer.name or "") end)
        for _, m in ipairs(v.missing) do
            local o = m.offer
            local icon = o.icon and ("|T" .. o.icon .. ":14|t ") or ""
            local notes = ""
            if o.needsRep then notes = notes .. " |cFFFF9900" .. L.NEEDS_REP .. "|r" end
            if o.faction == 1 then notes = notes .. " |cFFFF4444" .. FACTION_HORDE .. "|r"
            elseif o.faction == 2 then notes = notes .. " |cFF4488FF" .. FACTION_ALLIANCE .. "|r" end
            tt:AddDoubleLine(icon .. (ns.Collection.Link(o) or "?") .. "  |cFF999999(" .. L[o.kind] .. ")|r" .. notes,
                (b.money and GetMoneyString(m.amount, true)) or (Num(m.amount) .. (b.icon and (" |T" .. b.icon .. ":14|t") or "")), 1, 1, 1, 1, 1, 1)
        end
        local o = v.missing[1] and v.missing[1].offer
        if o then
            tt:AddLine(" ")
            local source = (o.source == "merchant" and L.SOURCE_MERCHANT)
                or (o.source == "att" and L.SOURCE_ATT) or L.SOURCE_JOURNAL
            tt:AddLine(source, 0.5, 0.5, 0.5)
        end
    end
end

-------------------------------------------------------------------------------
-- Refresh
-------------------------------------------------------------------------------
function frame:Refresh()
    local filter = ns.db.settings.filter
    for kind, b in pairs(self.filterButtons) do
        if kind == filter then b:LockHighlight() else b:UnlockHighlight() end
    end

    if not ns.Sources.done then
        ns.Sources:Start(function(p)
            status:SetText(L.SCANNING:format(math.floor(p * 100)))
        end, function() frame:Refresh() end)
        return
    end

    ns.namesPending = false
    local groups, missingTotal = ns.Model.Build(filter)
    -- Vendor names come from the game asynchronously: try again shortly
    if ns.namesPending and (self.nameRetries or 0) < 5 then
        self.nameRetries = (self.nameRetries or 0) + 1
        ns.Throttle("names", 1.5, function() if frame:IsShown() then frame:Refresh() end end)
    elseif not ns.namesPending then
        self.nameRetries = 0
    end
    local collapsed = ns.db.settings.collapsed
    local n = 0

    for _, g in ipairs(groups) do
        n = n + 1
        local header = GetLine(n)
        local isCollapsed = collapsed[g.name]
        SetupLine(header, 0, nil, (isCollapsed and "+ " or "- ") .. g.name, nil, "GameFontNormalLarge")
        header.onClick = function()
            collapsed[g.name] = not collapsed[g.name] or nil
            frame:Refresh()
        end

        if not isCollapsed then
            for _, b in ipairs(g.buckets) do
                n = n + 1
                local line = GetLine(n)
                local enough = b.have >= b.need
                local right = L.HAVE_NEED:format(Amount(b, b.have), Amount(b, b.need)) .. (b.money and GOLD_ICON or "") .. "  "
                if enough then
                    right = right .. "|cFF33FF33" .. L.ENOUGH .. "|r " .. CHECK
                else
                    right = right .. "|cFFFF4444" .. L.SHORT:format(Amount(b, b.need - b.have)) .. "|r " .. CROSS
                end
                SetupLine(line, 12, b.icon, b.name, right)
                line.tooltip = BucketTooltip(b)

                for _, v in ipairs(b.vendorList) do
                    n = n + 1
                    local vline = GetLine(n)
                    local where = v.zone and (v.name .. " |cFF999999(" .. v.zone .. ")|r") or v.name
                    SetupLine(vline, 40, nil, "|cFFCCCCCC" .. L.VENDOR_LINE:format(where, #v.missing, KindSummary(v.byKind)) .. "|r", nil, "GameFontHighlightSmall")
                    vline.tooltip = VendorTooltip(v, b)
                end
            end
        end
    end

    if n == 0 then
        n = 1
        SetupLine(GetLine(1), 0, nil, L.NOTHING)
    end
    for i = n + 1, #lines do lines[i]:Hide() end
    content:SetHeight(n * LINE_HEIGHT)
    status:SetText(L.FOOTER:format(missingTotal))
end

function frame:Toggle(forceShow)
    if self:IsShown() and not forceShow then
        self:Hide()
    else
        self:Show()
        self:Refresh()
    end
end
