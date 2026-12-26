local ADDON = ...
local ROW_HEIGHT, HEADER, PAD = 23, 34, 10
local CELL, ICON, TREE_GAP, TREE_HEADER = 30, 26, 12, 20
local SLOTS = {
    { 1, HEADSLOT }, { 2, NECKSLOT }, { 3, SHOULDERSLOT }, { 15, BACKSLOT },
    { 5, CHESTSLOT }, { 9, WRISTSLOT }, { 10, HANDSSLOT }, { 6, WAISTSLOT },
    { 7, LEGSSLOT }, { 8, FEETSLOT }, { 11, FINGER0SLOT }, { 12, FINGER1SLOT },
    { 13, TRINKET0SLOT }, { 14, TRINKET1SLOT }, { 16, MAINHANDSLOT },
    { 17, SECONDARYHANDSLOT }, { 18, RANGEDSLOT },
}
local GEAR_HEIGHT = HEADER + #SLOTS * ROW_HEIGHT + PAD
local MIN_WIDTH = PAD * 2 + 94 + 120 + 40
-- The client does not name its talent trees; these are left to right.
local TREE_NAMES = {
    WARRIOR = { "Arms", "Fury", "Protection" },
    PALADIN = { "Holy", "Protection", "Retribution" },
    HUNTER = { "Beast Mastery", "Marksmanship", "Survival" },
    ROGUE = { "Assassination", "Combat", "Subtlety" },
    PRIEST = { "Discipline", "Holy", "Shadow" },
    SHAMAN = { "Elemental", "Enhancement", "Restoration" },
    MAGE = { "Arcane", "Fire", "Frost" },
    WARLOCK = { "Affliction", "Demonology", "Destruction" },
    DRUID = { "Balance", "Feral Combat", "Restoration" },
}
local GetItemLevel = C_Item and C_Item.GetDetailedItemLevelInfo or GetDetailedItemLevelInfo
local GetItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo

local panels = {}
local talentCache = {} -- last good talents of inspected players, by GUID
local inspectedGUID    -- whose talents the client's inspect config holds

-- Some unit values are secret in combat; comparing or indexing with one errors.
local function Plain(value)
    if value ~= nil and not (issecretvalue and issecretvalue(value)) then return value end
end

local function Text(parent, font, justify)
    local text = parent:CreateFontString(nil, "OVERLAY", font)
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    return text
end

local function Sorted(nodes, field)
    local values = {}
    for i, node in ipairs(nodes) do values[i] = node[field] end
    table.sort(values)
    return values
end

-- Collapses sorted values that lie within `tolerance` of each other.
local function Distinct(values, tolerance)
    local out = {}
    for _, v in ipairs(values) do
        if not out[1] or v - out[#out] > tolerance then out[#out + 1] = v end
    end
    return out
end

-- The range that holds the real trees: the client parks hidden talents far
-- away from them, which would otherwise stretch the grid.
local function Inliers(values)
    local reach = (values[math.ceil(#values * 0.75)] - values[math.ceil(#values * 0.25)]) * 2.5
    if reach <= 0 then reach = math.huge end
    local mid = values[math.ceil(#values / 2)]
    return mid - reach, mid + reach
end

-- Reads a talent config. The client keeps the three classic trees side by
-- side in one C_Traits tree, so they are told apart by position: the two
-- widest gaps between columns separate the trees. Errors if the config
-- cannot be read; callers pcall it.
local function ReadTalents(configID, class)
    local all, purchased = {}, 0
    for _, treeID in ipairs(C_Traits.GetConfigInfo(configID).treeIDs) do
        for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
            local info = C_Traits.GetNodeInfo(configID, nodeID)
            local entryID = info.activeEntry and info.activeEntry.entryID or info.entryIDs and info.entryIDs[1]
            if entryID and info.posX and info.posY and (info.maxRanks or 0) > 0 then
                all[#all + 1] = {
                    x = info.posX, y = info.posY, entryID = entryID, maxRank = info.maxRanks,
                    purchased = info.ranksPurchased or 0,
                    active = math.max(info.activeRank or 0, info.currentRank or 0),
                }
                purchased = purchased + (info.ranksPurchased or 0)
            end
        end
    end
    if #all == 0 then return nil end

    local xLo, xHi = Inliers(Sorted(all, "x"))
    local yLo, yHi = Inliers(Sorted(all, "y"))
    local nodes = {}
    for _, n in ipairs(all) do
        if n.x >= xLo and n.x <= xHi and n.y >= yLo and n.y <= yHi then nodes[#nodes + 1] = n end
    end

    local xs = Sorted(nodes, "x")
    local spread = math.max(1, xs[#xs] - xs[1])
    local cols = Distinct(xs, spread * 0.02)
    local gaps = {}
    for i = 2, #cols do gaps[#gaps + 1] = { left = cols[i], size = cols[i] - cols[i - 1] } end
    table.sort(gaps, function(a, b) return a.size > b.size end)
    local lefts = { cols[1] }
    for i = 1, math.min(2, #gaps) do lefts[#lefts + 1] = gaps[i].left end
    table.sort(lefts)
    -- Column spacing: the median gap among those inside a tree.
    local colStep = #gaps > 2 and gaps[2 + math.ceil((#gaps - 2) / 2)].size or spread / 11

    local rows = Distinct(Sorted(nodes, "y"), colStep * 0.4)
    local rowGaps = {}
    for i = 2, #rows do rowGaps[#rowGaps + 1] = rows[i] - rows[i - 1] end
    table.sort(rowGaps)
    local rowStep = rowGaps[math.ceil(#rowGaps / 2)] or colStep

    local names = TREE_NAMES[class] or {}
    local data = { trees = {}, nodes = {}, rows = 1, total = 0 }
    for i, left in ipairs(lefts) do
        data.trees[i] = { name = names[i], left = left, points = 0, cols = 4 }
    end
    for _, n in ipairs(nodes) do
        local t = 1
        while data.trees[t + 1] and n.x >= data.trees[t + 1].left do t = t + 1 end
        n.tree = data.trees[t]
        n.col = math.floor((n.x - n.tree.left) / colStep + 0.5)
        n.row = math.floor((n.y - rows[1]) / rowStep + 0.5)
        if n.col <= 6 and n.row <= 10 then
            -- Inspection can report active ranks without purchased ones.
            n.rank = math.min(n.maxRank, purchased > 0 and n.purchased or n.active)
            n.tree.points = n.tree.points + n.rank
            data.total = data.total + n.rank
            n.tree.cols = math.max(n.tree.cols, n.col + 1)
            data.rows = math.max(data.rows, n.row + 1)

            local entry = C_Traits.GetEntryInfo(configID, n.entryID)
            local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID) or {}
            n.spellID = def.spellID
            n.name = def.overrideName or n.spellID and C_Spell.GetSpellName(n.spellID) or "?"
            n.icon = def.overrideIcon or n.spellID and C_Spell.GetSpellTexture(n.spellID) or 134400
            data.nodes[#data.nodes + 1] = n
        end
    end
    return data
end

local function ShowTalentTooltip(self)
    local n = self.node
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    -- Trait entry data has no name line, so set the title and append to it.
    GameTooltip:SetText(n.name, 1, 1, 1)
    local ok = GameTooltip.AppendInfo
        and pcall(GameTooltip.AppendInfo, GameTooltip, "GetTraitEntry", n.entryID, math.max(1, n.rank))
    if (not ok or GameTooltip:NumLines() <= 1) and n.spellID then
        pcall(GameTooltip.SetSpellByID, GameTooltip, n.spellID)
    end
    GameTooltip:AddLine((TOOLTIP_TALENT_RANK or "Rank %d/%d"):format(n.rank, n.maxRank), 1, 0.82, 0)
    GameTooltip:Show()
end

-- Builds a panel docked to the right of `parent` with a gear page and a
-- talent page for the unit that getUnit() returns. readTalents(unit, class)
-- returns that unit's talents. `key` names the panel's saved position in
-- GearListDB.
local function CreatePanel(key, parent, getUnit, readTalents)
    local panel = CreateFrame("Frame", "GearList_" .. key, parent, "BackdropTemplate")
    panel:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
    })
    panel:SetBackdropColor(0.05, 0.05, 0.07, 0.92)
    panel:SetBackdropBorderColor(0, 0, 0, 1)
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")

    function panel:Anchor()
        local pos = GearListDB and GearListDB[key] or { x = 6, y = 0 }
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", parent, "TOPRIGHT", pos.x, pos.y)
    end

    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        -- Store the offset from the parent panel so the list follows it.
        GearListDB = GearListDB or {}
        GearListDB[key] = {
            x = self:GetLeft() - parent:GetRight(),
            y = self:GetTop() - parent:GetTop(),
        }
        self:Anchor()
    end)

    local title = Text(panel, "GameFontNormal", "LEFT")
    title:SetPoint("TOPLEFT", PAD, -10)

    local line = panel:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", PAD, -28)
    line:SetPoint("TOPRIGHT", -PAD, -28)
    line:SetHeight(1)

    ---------------------------------------------------------------- gear page
    local gearPage = CreateFrame("Frame", nil, panel)
    gearPage:SetAllPoints()

    local rows = {}
    for i, slot in ipairs(SLOTS) do
        local row = CreateFrame("Button", nil, gearPage)
        row.id = slot[1]
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", PAD, -HEADER - (i - 1) * ROW_HEIGHT)
        row:SetPoint("RIGHT", -PAD, 0)

        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.08)

        row.label = Text(row, "GameFontDisableSmall", "LEFT")
        row.label:SetPoint("LEFT")
        row.label:SetWidth(66)
        row.label:SetText(slot[2])

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 70, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

        row.name = Text(row, "GameFontHighlight", "LEFT")
        row.name:SetPoint("LEFT", 94, 0)

        row.level = Text(row, "GameFontHighlightSmall", "RIGHT")
        row.level:SetPoint("RIGHT")

        row:SetScript("OnEnter", function(self)
            local unit = getUnit()
            if unit and GetInventoryItemLink(unit, self.id) then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetInventoryItem(unit, self.id)
                GameTooltip:Show()
                -- Comparing your own equipped item with itself is just noise.
                if unit == "player" and GameTooltip_HideShoppingTooltips then
                    GameTooltip_HideShoppingTooltips(GameTooltip)
                end
            end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnClick", function(self)
            local unit = getUnit()
            local link = unit and GetInventoryItemLink(unit, self.id)
            if link then HandleModifiedItemClick(link) end
        end)
        rows[i] = row
    end

    -- Returns true while some item is still loading.
    local function RefreshGear(unit)
        local widest, pending = 120, false
        for _, row in ipairs(rows) do
            local link = GetInventoryItemLink(unit, row.id)
            local name = link and link:match("%[(.-)%]")
            local texture = GetInventoryItemTexture(unit, row.id)
            row.icon:SetTexture(texture)
            if name and name ~= "" then
                local quality = GetInventoryItemQuality(unit, row.id) or select(3, GetItemInfo(link))
                local c = ITEM_QUALITY_COLORS[quality or 1]
                row.name:SetText(name)
                row.name:SetTextColor(c.r, c.g, c.b)
                row.level:SetText(GetItemLevel(link) or "")
            else
                -- An inspected item shows its icon before its link is cached.
                pending = pending or texture ~= nil
                row.name:SetText(texture and "..." or "-")
                row.name:SetTextColor(0.4, 0.4, 0.4)
                row.level:SetText("")
            end
            widest = math.max(widest, row.name:GetStringWidth())
        end
        panel:SetSize(PAD * 2 + 94 + widest + 40, GEAR_HEIGHT)
        return pending
    end

    -------------------------------------------------------------- talent page
    local talentPage = CreateFrame("Frame", nil, panel)
    talentPage:SetAllPoints()

    local unavailable = Text(talentPage, "GameFontDisable", "CENTER")
    unavailable:SetPoint("CENTER")
    unavailable:SetText((TALENTS or "Talents") .. ": " .. (UNAVAILABLE or "Unavailable"))

    local treeHeaders, buttons = {}, {}
    for i = 1, 3 do treeHeaders[i] = Text(talentPage, "GameFontHighlightSmall", "CENTER") end

    local function TalentButton(i)
        local button = CreateFrame("Button", nil, talentPage)
        button:SetSize(ICON, ICON)
        button.icon = button:CreateTexture(nil, "ARTWORK")
        button.icon:SetAllPoints()
        button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        button.rank = Text(button, "GameFontHighlightSmall", "RIGHT")
        button.rank:SetPoint("BOTTOMRIGHT", 3, -3)
        local font, size = button.rank:GetFont()
        button.rank:SetFont(font, size, "OUTLINE")
        local highlight = button:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.25)
        button:SetScript("OnEnter", ShowTalentTooltip)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
        buttons[i] = button
        return button
    end

    -- Returns true while the talents cannot be read yet.
    local function RefreshTalents(unit, class)
        local ok, data = pcall(readTalents, unit, class)
        if not ok then data = nil end

        local x = PAD
        for i, header in ipairs(treeHeaders) do
            local tree = data and data.trees[i]
            header:SetShown(tree ~= nil)
            if tree then
                tree.x = x
                header:SetPoint("TOP", talentPage, "TOPLEFT", x + tree.cols * CELL / 2, -HEADER)
                header:SetText((tree.name and tree.name .. "  " or "") .. tree.points)
                x = x + tree.cols * CELL + TREE_GAP
            end
        end

        local nodes = data and data.nodes or {}
        for i, n in ipairs(nodes) do
            local button = buttons[i] or TalentButton(i)
            button.node = n
            button:SetPoint("TOPLEFT", n.tree.x + n.col * CELL + (CELL - ICON) / 2,
                -HEADER - TREE_HEADER - n.row * CELL)
            button.icon:SetTexture(n.icon)
            button.icon:SetDesaturated(n.rank == 0)
            button.icon:SetAlpha(n.rank == 0 and 0.35 or 1)
            button.rank:SetText(n.rank > 0 and n.rank or "")
            if n.rank >= n.maxRank then
                button.rank:SetTextColor(1, 0.82, 0)
            else
                button.rank:SetTextColor(0.1, 1, 0.1)
            end
            button:Show()
        end
        for i = #nodes + 1, #buttons do buttons[i]:Hide() end

        unavailable:SetShown(not data)
        if data then
            panel:SetSize(x - TREE_GAP + PAD,
                math.max(GEAR_HEIGHT, HEADER + TREE_HEADER + data.rows * CELL + PAD))
        else
            panel:SetSize(MIN_WIDTH, GEAR_HEIGHT)
        end
        return not data
    end

    --------------------------------------------------------------------- tabs
    local waiting = false
    function panel:Refresh()
        local unit = getUnit()
        if not unit or not UnitExists(unit) then return end

        local _, class = UnitClass(unit)
        local color = RAID_CLASS_COLORS[class] or NORMAL_FONT_COLOR
        title:SetText((UnitName(unit)))
        title:SetTextColor(color.r, color.g, color.b)
        line:SetColorTexture(color.r, color.g, color.b, 0.6)

        local pending
        if self.showsTalents then
            pending = RefreshTalents(unit, class)
        else
            pending = RefreshGear(unit)
        end
        if pending and not waiting then
            waiting = true
            C_Timer.After(0.5, function()
                waiting = false
                if self:IsVisible() then self:Refresh() end
            end)
        end
    end

    local tabs = {}
    local function SelectTab(page)
        panel.showsTalents = page == talentPage
        for tabPage, tab in pairs(tabs) do
            local shade = tabPage == page and 1 or 0.5
            tab.text:SetTextColor(shade, shade, shade)
            tabPage:SetShown(tabPage == page)
        end
        panel:Refresh()
    end
    local function Tab(page, label)
        local tab = CreateFrame("Button", nil, panel)
        tab.text = Text(tab, "GameFontHighlightSmall", "CENTER")
        tab.text:SetPoint("CENTER")
        tab.text:SetText(label)
        tab:SetSize(tab.text:GetStringWidth() + 8, 18)
        tab:SetScript("OnClick", function() SelectTab(page) end)
        tabs[page] = tab
        return tab
    end
    -- Closing lasts only until the parent window is next opened.
    local close = CreateFrame("Button", nil, panel)
    close:SetSize(16, 18)
    close:SetPoint("TOPRIGHT", -PAD + 4, -6)
    close.text = Text(close, "GameFontHighlightSmall", "CENTER")
    close.text:SetPoint("CENTER")
    close.text:SetText("x")
    close.text:SetTextColor(0.5, 0.5, 0.5)
    local closeHighlight = close:CreateTexture(nil, "HIGHLIGHT")
    closeHighlight:SetAllPoints()
    closeHighlight:SetColorTexture(1, 1, 1, 0.25)
    close:SetScript("OnClick", function() panel:Hide() end)
    parent:HookScript("OnShow", function() panel:Show() end)

    local talentTab = Tab(talentPage, TALENTS or "Talents")
    talentTab:SetPoint("RIGHT", close, "LEFT", -2, 0)
    Tab(gearPage, BAG_FILTER_EQUIPMENT or "Gear"):SetPoint("RIGHT", talentTab, "LEFT", -2, 0)

    panel:SetSize(MIN_WIDTH, GEAR_HEIGHT)
    panel:SetScript("OnShow", panel.Refresh)
    panel:Anchor()
    SelectTab(gearPage)
    panels[key] = panel
    return panel
end

-- Reading the whole talent tree is the expensive part, so an inspected
-- player's talents are only read once the client says they have arrived.
local function ReadInspected(unit, class)
    local guid = Plain(UnitGUID(unit))
    if guid and guid == inspectedGUID then
        local ok, data = pcall(ReadTalents, Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID, class)
        -- A cleared inspection reads as no points; keep the last good talents.
        if ok and data and (data.total > 0 or not talentCache[guid]) then talentCache[guid] = data end
    end
    return guid and talentCache[guid]
end

local function CreateInspectPanel()
    if InspectFrame and not panels.inspect then
        CreatePanel("inspect", InspectFrame, function() return InspectFrame.unit end, ReadInspected)
    end
end

-- Events arrive in bursts, mostly about other players. Refresh a panel at
-- most once per frame, and only while it shows the page the event concerns.
local queued = {}
local function Queue(panel, talents)
    if not panel or panel.showsTalents ~= talents or not panel:IsVisible() then return end
    if not next(queued) then
        C_Timer.After(0, function()
            local batch = queued
            queued = {}
            for p in pairs(batch) do
                if p:IsVisible() then p:Refresh() end
            end
        end)
    end
    queued[panel] = true
end

local events = CreateFrame("Frame")
for _, event in ipairs({
    "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED", "UNIT_INVENTORY_CHANGED",
    "INSPECT_READY", "GET_ITEM_INFO_RECEIVED", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE",
}) do
    -- This client raises an error when registering an event it does not know.
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            -- 1.0 stored the character panel's offset at the top level.
            if GearListDB and GearListDB.x then
                GearListDB = { character = { x = GearListDB.x, y = GearListDB.y } }
            end
        elseif arg1 == "Blizzard_InspectUI" then
            CreateInspectPanel()
        end
    elseif event == "PLAYER_LOGIN" then
        CreatePanel("character", CharacterFrame, function() return "player" end, function(_, class)
            return ReadTalents(C_ClassTalents.GetActiveConfigID(), class)
        end)
        CreateInspectPanel()
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        Queue(panels.character, false)
    elseif event == "UNIT_INVENTORY_CHANGED" then
        if InspectFrame and arg1 == InspectFrame.unit then Queue(panels.inspect, false) end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        Queue(panels.character, false)
        Queue(panels.inspect, false)
    elseif event == "INSPECT_READY" then
        inspectedGUID = Plain(arg1)
        local unit = InspectFrame and InspectFrame.unit
        if inspectedGUID and unit and Plain(UnitGUID(unit)) == inspectedGUID then
            Queue(panels.inspect, false)
            Queue(panels.inspect, true)
            -- Inspected talents can finish filling in shortly after the event.
            for _, delay in ipairs({ 0.3, 1 }) do
                C_Timer.After(delay, function() Queue(panels.inspect, true) end)
            end
        end
    else -- the player's talents changed
        Queue(panels.character, true)
    end
end)

SLASH_GEARLIST1 = "/gearlist"
SlashCmdList.GEARLIST = function()
    GearListDB = nil
    for _, panel in pairs(panels) do panel:Anchor() end
end
