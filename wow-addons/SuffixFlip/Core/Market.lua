-- What things cost and what they sell for. One table per realm and faction.
--   market.price[key] = { p = lowest now, p2 = next lowest random-property ID with this name,
--     q = listed, t = last seen, id = random property ID, lv = item level of its key,
--     h = last nine hourly lows of a plain item, n = how many were taken, at = time of the last one }
--   market.sales[key] = { { t, price, own }, ... }
local _, ns = ...

local K = {}
ns.Market = K

local M, S = ns.Math, ns.Suffix

local HOUR, DAY = 3600, 86400
K.FRESH = 3 * DAY -- older listings no longer describe an item's price level
K.SALE_AGE = 21 * DAY
K.MAX_SALES = 40

local byItem = {} -- itemID -> { [suffixName] = price entry }, rebuilt at login
local scanID = 0

function K.Rebuild()
    byItem = {}
    for key, entry in pairs(ns.market.price) do
        local itemID, suffixName = S.ParseKey(key)
        if suffixName then
            byItem[itemID] = byItem[itemID] or {}
            byItem[itemID][suffixName] = entry
        end
    end
end
ns.Listen("LOADED", K.Rebuild)

function K.Entry(itemID, suffixName)
    return ns.market.price[S.Key(itemID, suffixName)]
end

function K.Suffixes(itemID)
    return byItem[itemID] or {}
end

function K.NewScan()
    scanID = scanID + 1
    return scanID
end

-- Records one browse row: the lowest price and quantity of one item key.
function K.Seen(itemID, suffixName, suffixID, itemLevel, price, quantity)
    local key = S.Key(itemID, suffixName)
    local now = ns.Now()
    local entry = ns.market.price[key]
    if not entry then
        entry = { n = 0 }
        ns.market.price[key] = entry
        if suffixName ~= "" then
            byItem[itemID] = byItem[itemID] or {}
            byItem[itemID][suffixName] = entry
        end
    end
    if entry.scan ~= scanID then
        -- First row for this name in this scan: everything known about its listings is old.
        entry.scan, entry.p, entry.p2, entry.q = scanID, nil, nil, 0
    end
    if not entry.p or price < entry.p then
        entry.p, entry.p2, entry.id2, entry.lv2 = price, entry.p, entry.id, entry.lv
        entry.id, entry.lv = suffixID, itemLevel
        entry.kq = quantity
    elseif not entry.p2 or price < entry.p2 then
        entry.p2, entry.id2, entry.lv2 = price, suffixID, itemLevel
    end
    entry.q = entry.q + quantity
    entry.t = now
    if suffixName == "" and (not entry.at or now - entry.at >= HOUR) then
        entry.n = entry.n + 1
        entry.h = entry.h or {}
        table.insert(entry.h, price)
        if #entry.h > 9 then
            table.remove(entry.h, 1)
        end
        entry.at = now
    end
    return entry
end

-- A stock check of one commodity, outside any scan.
function K.SeenCommodity(itemID, price, units)
    local entry = K.Entry(itemID, "")
    if entry then
        entry.scan = nil
    end
    return K.Seen(itemID, "", 0, 0, price, units)
end

-- After a complete pass, a name that never came up has nothing listed.
function K.CloseSuffixScan(started, qualities)
    for itemID, names in pairs(byItem) do
        local item = ns.db.items[itemID]
        if item and qualities[item.q] then
            for _, entry in pairs(names) do
                if entry.t < started then
                    entry.q = 0
                end
            end
        end
    end
end

-- Drops listings nobody has seen for 30 days so the saved file stays small.
function K.Prune()
    local now = ns.Now()
    for key, entry in pairs(ns.market.price) do
        entry.scan = nil
        if now - (entry.t or 0) > 30 * DAY then
            ns.market.price[key] = nil
        end
    end
    for key, list in pairs(ns.market.sales) do
        for index = #list, 1, -1 do
            if now - list[index][1] > K.SALE_AGE then
                table.remove(list, index)
            end
        end
        if #list == 0 then
            ns.market.sales[key] = nil
        end
    end
    for key, when in pairs(ns.market.cancels) do
        if now - when > DAY then
            ns.market.cancels[key] = nil
        end
    end
end
ns.On("PLAYER_LOGOUT", function()
    if ns.market then
        K.Prune()
    end
end)

-- Lowest listed price, or nil when unlisted or last seen too long ago.
function K.Lowest(itemID, suffixName)
    local entry = K.Entry(itemID, suffixName)
    if entry and entry.p and entry.q > 0 and ns.Now() - entry.t < K.FRESH then
        return entry.p, entry
    end
end

-- Whether a vanished auction could have been a real sale. Anyone can list at 9,999g and cancel, so
-- the price has to be near what the item's other suffixes and this name's multiplier suggest.
function K.Believable(itemID, suffixName, price)
    local base = K.Baseline(itemID, suffixName)
    if not base then
        return false
    end
    local item = ns.Items.Get(itemID)
    local mult = item and S.Multiplier(ns.market.mult, item.g, suffixName) or 2
    return price <= base * math.max(1, mult) * 3
end

function K.AddSale(key, price, own)
    local list = ns.market.sales[key] or {}
    ns.market.sales[key] = list
    table.insert(list, { ns.Now(), price, own and 1 or nil })
    if #list > K.MAX_SALES then
        table.remove(list, 1)
    end
end

function K.Sales(itemID, suffixName)
    local prices, own, lastOwn = {}, 0, nil
    local now = ns.Now()
    for _, sale in ipairs(ns.market.sales[S.Key(itemID, suffixName)] or {}) do
        if now - sale[1] <= K.SALE_AGE and (sale[3] or ns.set.countVanished) then
            table.insert(prices, sale[2])
            if sale[3] then
                own = own + 1
                lastOwn = sale[2]
            end
        end
    end
    return prices, own, lastOwn
end

-- The item's usual price: the median of what its other suffixes are listed for.
function K.Baseline(itemID, exceptSuffix)
    local prices = {}
    local now = ns.Now()
    for suffixName, entry in pairs(K.Suffixes(itemID)) do
        if suffixName ~= exceptSuffix and entry.p and now - entry.t < K.FRESH then
            table.insert(prices, entry.p)
        end
    end
    if #prices < 3 then
        return nil, #prices
    end
    return M.Median(prices), #prices
end

-- TradeSkillMaster's region sale average, when it is installed and knows the item.
local function FromTSM(itemID, entry)
    if not (TSM_API and TSM_API.GetCustomPriceValue and TSM_API.ToItemString) then
        return nil
    end
    local base = "item:" .. itemID
    local link = base
    if entry then
        local key = C_AuctionHouse.MakeItemKey(itemID, entry.lv or 0, entry.id or 0, 0)
        link = C_AuctionHouse.GetItemKeySampleLink(key) or ("item:%d::::::%d"):format(itemID, entry.id or 0)
    end
    local ok, itemString = pcall(TSM_API.ToItemString, link)
    if not ok or not itemString then
        return nil
    end
    if entry then
        -- The plain item's price says nothing about the suffix.
        local okBase, baseString = pcall(TSM_API.ToItemString, base)
        if not okBase or baseString == itemString then
            return nil
        end
    end
    local okPrice, price = pcall(TSM_API.GetCustomPriceValue, "DBRegionSaleAvg", itemString)
    local okRate, perDay = pcall(TSM_API.GetCustomPriceValue, "DBRegionSoldPerDay*1000", itemString)
    if okPrice and price and price > 0 then
        return price, okRate and perDay and math.floor(perDay / 1000 * 7) or 0
    end
end
K.FromTSM = FromTSM

-- The usual price of a plain item: TradeSkillMaster's average, else the middle of our last nine
-- hourly lows, once there are three. A single hour with one silly listing can't move it.
function K.Usual(itemID)
    local tsm = FromTSM(itemID)
    if tsm then
        return math.floor(tsm), "TSM"
    end
    local entry = K.Entry(itemID, "")
    if entry and entry.h and #entry.h >= 3 then
        return math.floor(M.Median(entry.h)), "Usual"
    end
end

-- What this item and suffix should sell for.
-- Returns { price, src, count, note } where src is "sold" (enough sales seen), "few" (some),
-- "tsm" or "est" (the item's usual price times the suffix multiplier, less a haircut).
--
-- Seen sales run low, because a copy listed at the plain item's price goes first. So the price is the
-- one three quarters of them stayed under. Some were cancels at a silly price, so until a sale of our
-- own backs the name up it can't pass one and a half times the estimate.
local function Estimate(itemID, suffixName)
    local item = ns.Items.Get(itemID)
    -- Sales beat listings: TradeSkillMaster's average for the item as a whole, when there is one.
    local sales = FromTSM(itemID)
    local base, seen = K.Baseline(itemID, suffixName)
    base = sales or base
    local mult = item and S.Multiplier(ns.market.mult, item.g, suffixName)
    if base and mult then
        return base * mult, base, mult, seen, sales and true or nil
    end
end

local function FromSales(itemID, suffixName, prices, own)
    local price = M.Percentile(prices, 0.75)
    local estimate = own == 0 and Estimate(itemID, suffixName)
    return math.floor(estimate and math.min(price, estimate * 1.5) or price)
end

function K.Value(itemID, suffixName)
    local prices, own, lastOwn = K.Sales(itemID, suffixName)
    if #prices >= ns.set.minSales and #prices > 0 then
        return { price = FromSales(itemID, suffixName, prices, own), src = "sold", count = #prices, own = own, lastOwn = lastOwn }
    end
    local entry = K.Entry(itemID, suffixName)
    local tsm, weekly
    if entry then
        tsm, weekly = FromTSM(itemID, entry)
    end
    if tsm then
        return { price = math.floor(tsm), src = "tsm", count = weekly, own = own, lastOwn = lastOwn }
    end
    if #prices > 0 then
        return { price = FromSales(itemID, suffixName, prices, own), src = "few", count = #prices, own = own, lastOwn = lastOwn }
    end
    if suffixName and suffixName ~= "" then
        local full, base, mult, seen, sales = Estimate(itemID, suffixName)
        if full then
            return { price = math.floor(full * (1 - ns.set.estimateHaircut / 100)), src = "est", count = 0, full = math.floor(full),
                base = base, mult = mult, others = seen, own = 0, sales = sales }
        end
    end
end

-- Learns what each suffix is worth, per armor type, as a multiple of the item's usual price.
-- One item gives one ratio; the multiplier is the median over items.
function K.LearnMultipliers()
    local ratios = {}
    local now = ns.Now()
    for itemID, names in pairs(byItem) do
        local item = ns.db.items[itemID]
        local prices, list = {}, {}
        for suffixName, entry in pairs(names) do
            if entry.p and now - entry.t < K.FRESH then
                table.insert(prices, entry.p)
                list[suffixName] = entry.p
            end
        end
        if item and item.g and #prices >= 4 then
            local base = M.Median(prices)
            for suffixName, price in pairs(list) do
                local id = item.g .. "|" .. suffixName
                ratios[id] = ratios[id] or {}
                table.insert(ratios[id], price / base)
            end
        end
    end
    local learned = 0
    for id, values in pairs(ratios) do
        ns.market.mult[id] = { m = M.Median(values), n = #values, t = now }
        learned = learned + 1
    end
    return learned
end
