-- Learns real sales by watching individual auctions. Every item search lists auction IDs with the
-- time each has left. An auction that disappears while it still had time on it was bought or
-- cancelled. When the same seller relists the same name, it counts as a cancel; otherwise it is
-- recorded as a sale at its buyout. That makes these likely sales, unlike our own, which are certain.
local _, ns = ...

local L = { queue = {}, checked = 0 }
ns.Learn = L

local S = ns.Suffix

L.MAX_ITEMS = 400
L.RECHECK = 1500 -- seconds before the same item is worth another look

local BAND_MIN = { [0] = 0, [1] = 1800, [2] = 7200, [3] = 43200 }

local function SecondsLeft(info)
    if info.timeLeftSeconds then
        return info.timeLeftSeconds
    end
    local ok, low = pcall(C_AuctionHouse.GetTimeLeftBandInfo, info.timeLeft)
    if ok and low then
        return low
    end
    return BAND_MIN[info.timeLeft] or 0
end

local function OwnerOf(info)
    return info.owners and info.owners[1] or ""
end

-- Reads every copy of an item, whatever its suffix, from the last "sell" search for it.
-- Returns auctions = { [auctionID] = { suffixName, buyout, expires, owner, mine } }, complete.
function L.ReadCopies(itemKey)
    local auctions, highest = {}, 0
    for index = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, index)
        if info and info.buyoutAmount and info.buyoutAmount > 0 then
            local suffixName = ns.Items.SuffixFromLink(info.itemLink)
            if suffixName == nil and info.itemKey then
                suffixName = ns.Items.SuffixName(info.itemKey)
            end
            -- "?" is a name still loading. Leaving it out would make it look sold next time.
            auctions[info.auctionID] = {
                suffixName or "?", info.buyoutAmount, ns.Now() + SecondsLeft(info), OwnerOf(info),
                (info.containsOwnerItem or info.containsAccountItem) and 1 or nil,
                info.itemKey and info.itemKey.itemSuffix or 0,
            }
            highest = math.max(highest, info.buyoutAmount)
        end
    end
    return auctions, C_AuctionHouse.HasFullItemSearchResults(itemKey), highest
end

-- Compares two looks at one item and returns the auctions that were probably bought.
function L.Vanished(before, after, complete, highest, now)
    local count = 0
    for _ in pairs(before) do
        count = count + 1
    end
    if count > 1 and next(after) == nil then
        return {} -- a whole item doesn't sell out at once; that was a bad answer
    end
    local relisted, stays = {}, {}
    for auctionID, auction in pairs(after) do
        if not before[auctionID] then
            relisted[auction[4] .. "|" .. auction[1]] = true
        elseif not auction[5] then
            stays[auction[1]] = math.min(stays[auction[1]] or auction[2], auction[2])
        end
    end
    local list = {}
    for auctionID, auction in pairs(before) do
        list[#list + 1] = { auctionID, auction }
    end
    table.sort(list, function(a, b)
        if a[2][2] ~= b[2][2] then
            return a[2][2] < b[2][2]
        end
        return a[1] < b[1]
    end)
    local sold, counted = {}, {}
    for _, pair in ipairs(list) do
        local auctionID, auction = pair[1], pair[2]
        local seller = auction[4] .. "|" .. auction[1]
        local couldExpire = auction[3] <= now + 60
        local hidden = not complete and auction[2] >= highest
        -- Nobody buys the dear copy while a cheaper one stands, and one seller pulling several at once
        -- is tidying up.
        local undercut = stays[auction[1]] and stays[auction[1]] < auction[2]
        local cancelled = auction[4] ~= "" and relisted[seller] or counted[seller] or undercut
        if not after[auctionID] and not couldExpire and not hidden and not cancelled and not auction[5] then
            counted[seller] = true
            sold[#sold + 1] = { suffix = auction[1], price = auction[2], auctionID = auctionID }
        end
    end
    return sold
end

function L.Record(itemID, itemKey)
    local auctions, complete, highest = L.ReadCopies(itemKey)
    local snaps = ns.market.snap
    local before = snaps[itemID]
    local now = ns.Now()
    local found = 0
    if before and now - before.t < 86400 then
        for _, sale in ipairs(L.Vanished(before.a, auctions, complete, highest, now)) do
            -- Anything we bought ourselves is no evidence of what others pay.
            if sale.suffix ~= "" and sale.suffix ~= "?" and not ns.Ledger.BoughtAuction(sale.auctionID)
                and ns.Market.Believable(itemID, sale.suffix, sale.price) then
                ns.Market.AddSale(S.Key(itemID, sale.suffix), sale.price)
                found = found + 1
            end
        end
    end
    snaps[itemID] = { t = now, a = auctions }
    L.checked = L.checked + 1
    return found
end

function L.Prune()
    local list = {}
    for itemID, snap in pairs(ns.market.snap) do
        list[#list + 1] = { itemID, snap.t }
    end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    for index = L.MAX_ITEMS + 1, #list do
        ns.market.snap[list[index][1]] = nil
    end
end
ns.On("PLAYER_LOGOUT", function()
    if ns.market then
        L.Prune()
    end
end)

local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false } }
L.SORTS = SORTS

-- An update can arrive before the results do, so an empty list only counts when it is final.
function L.Answered(itemKey)
    return C_AuctionHouse.GetNumItemSearchResults(itemKey) > 0 or C_AuctionHouse.HasFullItemSearchResults(itemKey)
end

-- Searches for every copy of an item with any suffix, the way Blizzard's Sell tab does. That search
-- only answers for equipment; other items get the plain one.
function L.SearchCopies(itemID, group, front, done)
    local itemKey = C_AuctionHouse.MakeItemKey(itemID, 0, 0, 0)
    ns.Queue.Push({
        group = group, name = "copies of " .. itemID, front = front, retries = 1,
        send = function()
            local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
            local equipment = ns.Items.IsGear(itemID)
            if info and info.isEquipment ~= nil then
                equipment = info.isEquipment
            end
            if equipment then
                C_AuctionHouse.SendSellSearchQuery(itemKey, SORTS, true)
            else
                C_AuctionHouse.SendSearchQuery(itemKey, SORTS, true)
            end
        end,
        events = {
            ITEM_SEARCH_RESULTS_UPDATED = function(key)
                return key and key.itemID == itemID and L.Answered(itemKey)
            end,
        },
        done = function(ok)
            if ok then
                L.Record(itemID, itemKey)
            end
            if done then
                done(ok, itemKey)
            end
        end,
    })
end

-- Items worth learning: the ones behind the best estimated deals, then the ones already followed.
function L.Plan()
    local seen, list = {}, {}
    local now = ns.Now()
    local function Add(itemID)
        local snap = ns.market.snap[itemID]
        if not seen[itemID] and (not snap or now - snap.t > L.RECHECK) then
            seen[itemID] = true
            list[#list + 1] = itemID
        end
    end
    for _, deal in ipairs(ns.Scan.deals) do
        if deal.value.src ~= "sold" then
            Add(deal.itemID)
        end
    end
    local followed = {}
    for itemID, snap in pairs(ns.market.snap) do
        followed[#followed + 1] = { itemID, snap.t }
    end
    table.sort(followed, function(a, b) return a[2] < b[2] end)
    for _, pair in ipairs(followed) do
        Add(pair[1])
    end
    return list
end

local function Next()
    if #L.queue == 0 or ns.Queue.Has("learn") then
        return
    end
    -- Leave part of the budget for checks and paging.
    if ns.Queue.Budget() < 30 or ns.Scan.Running() ~= "suffix" then
        return
    end
    L.SearchCopies(table.remove(L.queue, 1), "learn")
end

ns.Listen("PASS_DONE", function(mode)
    if mode == "suffix" and ns.set.learnSales then
        L.queue = L.Plan()
    end
end)

ns.Listen("SCAN_STATE", function()
    if ns.Scan.Running() ~= "suffix" then
        L.queue = {}
        ns.Queue.Clear("learn")
    end
end)

ns.Listen("LOADED", function()
    C_Timer.NewTicker(0.5, Next)
end)
