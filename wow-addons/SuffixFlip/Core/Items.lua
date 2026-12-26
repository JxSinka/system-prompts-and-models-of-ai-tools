-- Item facts (vendor price, base name, armor type) and suffix names. The client loads these on
-- demand, so every lookup can answer nil now and succeed after an event.
local _, ns = ...

local I = {}
ns.Items = I

local S = ns.Suffix
local requested = {}
local waiting = 0

local function Request(itemID)
    if not requested[itemID] then
        requested[itemID] = GetTime()
        waiting = waiting + 1
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

-- Returns { n = base name, v = vendor price, g = group, q = quality, l = required level,
-- i = item level, s = stack size } or nil while the client loads it.
function I.Get(itemID)
    local cached = ns.db.items[itemID]
    if cached then
        return cached
    end
    local name, _, quality, itemLevel, minLevel, _, _, stack, equipLoc, _, sellPrice, classID, subclassID =
        C_Item.GetItemInfo(itemID)
    if not name then
        Request(itemID)
        return nil
    end
    cached = {
        n = name,
        v = sellPrice or 0,
        g = S.Group(classID, subclassID, equipLoc),
        w = classID == 2 or nil,
        q = quality,
        l = minLevel,
        i = itemLevel,
        s = stack,
    }
    ns.db.items[itemID] = cached
    return cached
end

local function Loaded(itemID)
    if itemID and requested[itemID] then
        requested[itemID] = nil
        waiting = waiting - 1
        ns.Fire("ITEM_LOADED", itemID)
    end
end

ns.On("GET_ITEM_INFO_RECEIVED", Loaded)
ns.On("ITEM_DATA_LOAD_RESULT", Loaded)

function I.Waiting()
    return waiting
end

local function IsGear(itemID)
    local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
    return classID == 2 or classID == 4
end
I.IsGear = IsGear

-- true, false, or nil while the client loads the item. Guessing here sends the wrong kind of search,
-- which never gets an answer.
function I.IsCommodity(itemKey)
    local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
    if info then
        return info.isCommodity
    elseif IsGear(itemKey.itemID) then
        return false
    end
    C_Item.RequestLoadItemDataByID(itemKey.itemID)
end

-- "" means the item has no suffix; nil means not known yet.
function I.SuffixName(itemKey)
    local suffixID = itemKey.itemSuffix or 0
    if suffixID == 0 then
        if not IsGear(itemKey.itemID) then
            return ""
        end
        -- In case Forever keeps a suffix somewhere other than the key's suffix field, trust the name.
        local item = I.Get(itemKey.itemID)
        if not item then
            return nil
        end
        local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
        if not info then
            return nil -- still loading; calling it plain would hide the item from the Suffix tab
        end
        return S.Split(info.itemName, item.n) or ""
    end
    local name = ns.db.suffixNames[suffixID]
    if name then
        return name
    end
    local base = I.Get(itemKey.itemID)
    if not base then
        return nil
    end
    local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
    name = info and S.Split(info.itemName, base.n)
    if not name then
        local link = C_AuctionHouse.GetItemKeySampleLink and C_AuctionHouse.GetItemKeySampleLink(itemKey)
        name = S.Split(S.NameFromLink(link), base.n)
    end
    if not name then
        local full = C_Item.GetItemInfo(("item:%d::::::%d"):format(itemKey.itemID, suffixID))
        name = S.Split(full, base.n)
    end
    if name then
        ns.db.suffixNames[suffixID] = name
    end
    return name
end

-- Reads the suffix from the name in the link. On Forever a suffix is a bonus ID near the end of the
-- link; on Classic it was the seventh field. The name says the same thing in both.
-- Returns suffix name, item ID. The name is nil while the item is still loading.
function I.SuffixFromLink(link)
    local itemID, suffixID = S.IDFromLink(link)
    if not itemID then
        return nil
    end
    local full = S.NameFromLink(link)
    if not full or full == "" then
        -- The client writes [] for an item it hasn't loaded. That says nothing about a suffix.
        if not IsGear(itemID) then
            return "", itemID
        end
        I.Get(itemID)
        return ns.db.suffixNames[suffixID], itemID
    end
    if not IsGear(itemID) then
        return "", itemID
    end
    local base = I.Get(itemID)
    if not base then
        return S.Split(full), itemID
    end
    return S.Split(full, base.n) or "", itemID
end

function I.DisplayName(itemID, suffixName)
    local item = I.Get(itemID)
    local name = item and item.n or ("item " .. itemID)
    if suffixName and suffixName ~= "" then
        name = name .. " " .. suffixName
    end
    return name
end

local QUALITY = { [0] = "ff9d9d9d", "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee", "ffff8000" }

function I.ColoredName(itemID, suffixName)
    local item = I.Get(itemID)
    return ("|c%s%s|r"):format(QUALITY[item and item.q or 1] or QUALITY[1], I.DisplayName(itemID, suffixName))
end

-- Disenchant results by item level, for uncommon items: { max item level, dust, amount, essence,
-- amount, shard }. Classic rates; nobody has published Forever's.
local DE = {
    { 15, 10940, 1.5, 10938, 1.5, nil },
    { 20, 10940, 2.5, 10939, 1.5, 10978 },
    { 25, 10940, 5, 10998, 1.5, 10978 },
    { 30, 11083, 1.5, 11082, 1.5, 11084 },
    { 35, 11083, 3.5, 11134, 1.5, 11138 },
    { 40, 11137, 1.5, 11135, 1.5, 11139 },
    { 45, 11137, 3.5, 11174, 1.5, 11177 },
    { 50, 11176, 1.5, 11175, 1.5, 11178 },
    { 55, 11176, 3.5, 16202, 1.5, 14343 },
    { 60, 16204, 1.5, 16203, 1.5, 14344 },
    { 65, 16204, 3.5, 16203, 2.5, 14344 },
}

-- What a material is worth. One listing at a silly price must not make every green look like gold,
-- so a price needs real stock behind it and never beats the usual one.
local function MaterialPrice(itemID, stock)
    local lowest, entry = ns.Market.Lowest(itemID)
    if not lowest or entry.q < stock then
        return nil
    end
    local usual = ns.Market.Usual(itemID)
    return usual and math.min(usual, lowest) or lowest
end

-- Expected sale value of the materials after the auction house cut, or nil without prices.
function I.DisenchantValue(itemID)
    local item = I.Get(itemID)
    if not item or item.q ~= 2 or not item.g or not item.i or item.i < 5 then
        return nil
    end
    for _, row in ipairs(DE) do
        if item.i <= row[1] then
            local dust = MaterialPrice(row[2], 10)
            local essence = MaterialPrice(row[4], 5) or 0
            local shard = row[6] and MaterialPrice(row[6], 5) or 0
            if not dust then
                return nil
            end
            local dustRate, essenceRate = 0.75, 0.20
            if item.w then
                dustRate, essenceRate = 0.20, 0.75
            end
            local gross = dustRate * row[3] * dust + essenceRate * row[5] * essence + 0.05 * shard
            return ns.Math.Net(math.floor(gross))
        end
    end
end
