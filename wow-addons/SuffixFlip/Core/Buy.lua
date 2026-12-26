-- Checking a live price and buying. The client only accepts PlaceBid and StartCommoditiesPurchase
-- from a real click or key press, so nothing here buys on its own.
local _, ns = ...

local B = {}
ns.Buy = B

local M, S = ns.Math, ns.Suffix

B.checked = nil -- the live listing the next Buy click would take
B.pending = nil -- a purchase waiting for the server
B.commodity = nil
B.sent = {} -- auction ID -> purchase, kept five minutes in case the answer comes late
B.late = nil -- a confirmed commodity order that timed out

local ITEM_SORTS = {
    { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false },
    { sortOrder = Enum.AuctionHouseSortOrder.Bid, reverseSort = false },
}
local COMMODITY_SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }

-- Cheapest two buyouts in the last search for this key, leaving out our own auctions.
local function ReadLive(itemKey)
    local cheapest, second, ownLowest
    for index = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, index)
        local buyout = info and info.buyoutAmount
        if buyout and buyout > 0 then
            if info.containsOwnerItem or info.containsAccountItem then
                ownLowest = math.min(ownLowest or buyout, buyout)
            elseif not cheapest or buyout < cheapest.buyoutAmount then
                second = cheapest and cheapest.buyoutAmount
                cheapest = info
            elseif not second or buyout < second then
                second = buyout
            end
            -- One row can stand for several identical auctions.
            if cheapest == info and (info.quantity or 1) > 1 then
                second = buyout
            end
        end
    end
    return cheapest, second, ownLowest
end

-- Asks the server for the live listing behind a deal. kind is "suffix", "vendor" or "disenchant".
-- done(check) gets { ok, reason, auctionID, buy, ... }.
function B.Check(deal, kind, done)
    B.checked = nil
    ns.Queue.Clear("check")
    local itemKey = deal.itemKey
    local name = ns.Items.DisplayName(deal.itemID, deal.suffix)
    ns.SetStatus("Checking " .. name .. "...")
    ns.Queue.Push({
        group = "check", name = "check", front = true, retries = 1,
        send = function()
            C_AuctionHouse.SendSearchQuery(itemKey, ITEM_SORTS, true)
        end,
        events = {
            ITEM_SEARCH_RESULTS_UPDATED = function(key)
                return key and key.itemID == itemKey.itemID and (key.itemSuffix or 0) == (itemKey.itemSuffix or 0)
                    and ns.Learn.Answered(itemKey)
            end,
            COMMODITY_SEARCH_RESULTS_UPDATED = function(id)
                return id == itemKey.itemID and "failed" or nil
            end,
        },
        done = function(ok)
            local check = B.Judge(deal, kind, ok)
            if check.ok then
                B.checked = check
                ns.Queue.Hold(20)
                ns.SetStatus("Ready to buy " .. name .. " for " .. M.Plain(check.buy))
            else
                ns.SetStatus(name .. ": " .. check.reason)
            end
            if done then
                done(check)
            end
            ns.Fire("CHECKED", check)
        end,
    })
end

function B.Judge(deal, kind, answered)
    local check = { deal = deal, kind = kind, itemID = deal.itemID, suffix = deal.suffix, time = GetTime() }
    local function No(reason)
        check.reason = reason
        return check
    end
    if not answered then
        return No("the auction house did not answer")
    end
    local live, second, ownLowest = ReadLive(deal.itemKey)
    local key = deal.suffix and S.Key(deal.itemID, deal.suffix)
    local entry = key and ns.market.price[key]
    if not live then
        if entry and entry.id == deal.itemKey.itemSuffix then
            -- A browse row can show the bid of an auction without a buyout, so remember the price.
            ns.Scan.RememberGone(key, entry.p)
            entry.q = 0
            ns.Scan.RefreshDeal(key)
        elseif deal.id then
            ns.Scan.RememberGone(deal.id, deal.buy)
            ns.Scan.vendorDeals[deal.id], ns.Scan.deDeals[deal.id] = nil, nil
            ns.Fire("VENDOR")
        end
        return No("gone, or it has no buyout")
    end
    check.auctionID, check.buy, check.link = live.auctionID, live.buyoutAmount, live.itemLink
    if live.itemLink and deal.suffix then
        local suffixName, itemID = ns.Items.SuffixFromLink(live.itemLink)
        if itemID ~= deal.itemID or (suffixName and suffixName ~= deal.suffix) then
            return No("the listing is a different item: " .. (S.NameFromLink(live.itemLink) or "?"))
        end
    end
    if check.buy > GetMoney() then
        return No("you can't afford " .. M.Plain(check.buy))
    end
    if kind == "vendor" then
        check.profit = deal.vendor - check.buy
        check.sell = deal.vendor
        if check.buy > M.Spendable(GetMoney(), ns.set.reservePct) then
            return No(("that would dip into the %d%% you keep in your purse"):format(ns.set.reservePct))
        elseif check.profit < math.max(1, ns.set.vendorMinProfit) then
            return No(("now %s, the vendor pays %s"):format(M.Plain(check.buy), M.Plain(deal.vendor)))
        end
    elseif kind == "disenchant" then
        check.sell = math.min(deal.value, ns.Items.DisenchantValue(deal.itemID) or 0)
        check.profit = check.sell - check.buy
        if check.buy > ns.Scan.BuyCap() then
            return No(("over %s, your limit for one buy"):format(M.Plain(ns.Scan.BuyCap(), 2)))
        elseif check.profit < math.max(1, ns.set.disenchantMinProfit) then
            return No(("now %s, materials are worth %s"):format(M.Plain(check.buy), M.Plain(check.sell)))
        end
    else
        -- Copies with the same name but other stat rolls compete too.
        local nextCopy = second
        if entry and entry.p and entry.q > 0 then
            local other = entry.id ~= deal.itemKey.itemSuffix and entry.p or entry.p2
            if other and (not nextCopy or other < nextCopy) then
                nextCopy = other
            end
            if entry.id == deal.itemKey.itemSuffix then
                entry.p, entry.t = check.buy, ns.Now()
            end
        end
        if ownLowest and (not nextCopy or ownLowest < nextCopy) then
            nextCopy = ownLowest + 1 -- selling next to our own copy at its price is fine
        end
        local fresh = ns.Scan.Appraise(deal.itemID, deal.suffix, check.buy, nextCopy)
        if not fresh then
            return No("no resale price known")
        end
        check.sell, check.profit, check.pct = fresh.sell, fresh.profit, fresh.pct
        check.nextCopy, check.fresh = nextCopy, fresh
        if fresh.capped and fresh.pct < ns.set.minProfitPct then
            -- Later passes can't see that copy, so remember it.
            ns.Scan.RememberCopy(key, check.buy, nextCopy)
            ns.Scan.RefreshDeal(key)
            return No(("another copy is listed at %s, so the resale does not pay"):format(M.Plain(nextCopy)))
        end
        if fresh.profit <= 0 then
            return No(("now %s, no profit left"):format(M.Plain(check.buy)))
        end
        if check.buy > deal.buy and fresh.pct < math.min(deal.pct, ns.set.minProfitPct) then
            ns.Scan.RefreshDeal(key)
            return No("the price went up to " .. M.Plain(check.buy))
        end
        if check.buy + ns.Scan.Deposit(deal.itemID) > GetMoney() then
            return No("you could not afford to list it afterwards")
        end
        if deal.pass and not fresh.pass then
            ns.Scan.RefreshDeal(key)
            return No(select(2, next(fresh.fails)))
        end
        -- The list already showed this one missing a rule and the player asked anyway, so just warn.
        for _, reason in pairs(fresh.fails) do
            check.warning = check.warning and check.warning .. "; " .. reason or reason
        end
        ns.Scan.RefreshDeal(key)
    end
    check.ok = true
    return check
end

-- Must run inside a click. Takes the auction the last check found, at exactly that price.
function B.Confirm()
    local check = B.checked
    if not check then
        return false, "nothing checked"
    end
    if GetTime() - check.time > 30 then
        B.checked = nil
        return false, "that check is old, check again"
    end
    if B.pending then
        return false, "still waiting for the last purchase"
    end
    if not ns.Queue.Ready() then
        return false, "the auction house is busy, click again"
    end
    B.checked = nil
    B.pending = check
    check.sent = GetTime()
    B.sent[check.auctionID] = check
    ns.SetStatus("Buying " .. ns.Items.DisplayName(check.itemID, check.suffix) .. "...")
    C_AuctionHouse.PlaceBid(check.auctionID, check.buy)
    ns.Fire("BUYING", check)
    return true
end

local function Settle(check, ok, message)
    if check == B.pending then
        B.pending = nil
        ns.Queue.Release()
    end
    if ok then
        B.sent[check.auctionID] = nil
    end
    local deal = check.deal
    if ok then
        local suffixName = check.suffix
        if not suffixName then
            suffixName = ns.Items.SuffixName(deal.itemKey) or ""
        end
        ns.Ledger.Bought({
            key = S.Key(check.itemID, suffixName), itemID = check.itemID, price = check.buy, qty = 1,
            src = check.kind, auctionID = check.auctionID, sell = check.sell,
            margin = check.kind == "vendor" and check.profit or nil,
        })
        ns.SetStatus("Bought " .. ns.Items.DisplayName(check.itemID, suffixName) .. " for " .. M.Plain(check.buy))
    else
        ns.SetStatus("Not bought: " .. (message or "no reason given"))
    end
    if check.kind == "suffix" then
        local entry = ns.market.price[deal.key]
        if entry and (ok or message == "someone was faster") then
            -- That listing is gone; the next cheapest is what's left.
            if entry.p2 then
                entry.p, entry.id, entry.lv = entry.p2, entry.id2, entry.lv2
            else
                entry.p = check.nextCopy
            end
            entry.p2, entry.id2, entry.lv2 = nil, nil, nil
            entry.q = math.max(0, entry.q - 1)
            if not entry.p then
                entry.q = 0
            end
        end
        ns.Scan.RefreshDeal(deal.key)
    elseif deal.id then
        ns.Scan.vendorDeals[deal.id] = nil
        ns.Scan.deDeals[deal.id] = nil
        ns.Fire("VENDOR")
    end
    ns.Fire("BOUGHT", ok, check)
end

ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
    local check = B.sent[auctionID or 0]
    if not check and (auctionID or 0) == 0 then
        check = B.pending
    end
    if check then
        Settle(check, true)
    end
end)

local ERRORS = {}
for name, text in pairs({
    NotEnoughMoney = "not enough gold", ItemNotFound = "someone was faster", BidOwn = "that is your own auction",
    DatabaseError = "the auction house had an error", HigherBid = "someone bid higher",
    ItemNotAvailable = "someone was faster", HasRestriction = "your account can't buy that", IsBusy = "the auction house is busy",
    Unavailable = "the auction house is unavailable", ItemHasQuote = "someone else is buying it",
}) do
    local id = Enum.AuctionHouseError and Enum.AuctionHouseError[name]
    if id then
        ERRORS[id] = text
    end
end

ns.On("AUCTION_HOUSE_SHOW_ERROR", function(errorID)
    -- One event serves every kind of failure. An unknown error, or one that a post could have caused,
    -- leaves the purchase waiting for its own answer.
    local reason = ERRORS[errorID]
    if not reason or ns.Sell.pending and not ns.Sell.pending.needsConfirm then
        return
    end
    if B.pending then
        Settle(B.pending, false, reason)
    end
    if B.commodity and not B.commodity.confirmed then
        B.CommodityFailed(reason)
    end
end)

-- The game refuses purchases, posts and cancels it doesn't tie to a click.
local function Blocked(addon, action)
    if addon ~= ns.name then
        return
    end
    ns.lastError = "blocked: " .. tostring(action)
    if ns.set and ns.set.wheel then
        ns.set.wheel = false
        ns.Print("The game blocked an action from the mouse wheel, so wheel buying is off again. Click instead.")
    end
    if B.pending then
        B.sent[B.pending.auctionID] = nil
        Settle(B.pending, false, "the game blocked it")
    end
    if B.commodity and not B.commodity.confirmed then
        B.CommodityFailed("the game blocked it")
    end
end
ns.On("ADDON_ACTION_BLOCKED", Blocked)
ns.On("ADDON_ACTION_FORBIDDEN", Blocked)

--------------------------------------------------------------------------------------------------
-- Commodities: cloth, ore, feathers. The game quotes a total first and buys on confirmation.

function B.ReadTiers(itemID)
    local tiers, own = {}, 0
    for index = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, index)
        if info and info.unitPrice and info.unitPrice > 0 then
            local mine = info.numOwnerItems or 0
            own = own + mine
            local quantity = info.quantity - mine
            if quantity > 0 then
                local last = tiers[#tiers]
                if last and last.price == info.unitPrice then
                    last.qty = last.qty + quantity
                else
                    tiers[#tiers + 1] = { price = info.unitPrice, qty = quantity }
                end
            end
        end
    end
    table.sort(tiers, function(a, b) return a.price < b.price end)
    return tiers, own
end

function B.SearchCommodity(itemID, group, front, done)
    local itemKey = C_AuctionHouse.MakeItemKey(itemID, 0, 0, 0)
    ns.Queue.Push({
        group = group, name = "stock of " .. itemID, front = front, retries = 1,
        send = function()
            C_AuctionHouse.SendSearchQuery(itemKey, COMMODITY_SORTS, true)
        end,
        events = {
            -- The first update can be empty; the final word is RECEIVED, which carries no item ID.
            COMMODITY_SEARCH_RESULTS_UPDATED = function(id)
                return id == itemID and (C_AuctionHouse.GetNumCommoditySearchResults(itemID) > 0
                    or C_AuctionHouse.HasFullCommoditySearchResults(itemID))
            end,
            COMMODITY_SEARCH_RESULTS_RECEIVED = function()
                return C_AuctionHouse.HasFullCommoditySearchResults(itemID)
            end,
            -- A plain item answers here instead.
            ITEM_SEARCH_RESULTS_UPDATED = function(key)
                return key and key.itemID == itemID and "failed" or nil
            end,
        },
        done = function(ok)
            if ok then
                local tiers, own = B.ReadTiers(itemID)
                done(true, tiers, own)
            else
                done(false)
            end
        end,
    })
end

-- Must run inside a click. `total` is what the button showed; a dearer quote is turned down.
function B.StartCommodity(order)
    if B.commodity or B.late then
        return false, "still waiting for the last purchase"
    end
    if order.qty <= 0 then
        return false, "nothing to buy"
    end
    if order.total > GetMoney() then
        return false, "you can't afford " .. M.Plain(order.total)
    end
    if not ns.Queue.Ready() then
        return false, "the auction house is busy, click again"
    end
    B.commodity = order
    order.sent = GetTime()
    ns.Queue.Hold(15)
    ns.SetStatus(("Buying %d %s..."):format(order.qty, ns.Items.DisplayName(order.itemID)))
    C_AuctionHouse.StartCommoditiesPurchase(order.itemID, order.qty)
    return true
end

function B.CommodityFailed(reason)
    local order = B.commodity
    B.commodity = nil
    ns.Queue.Release()
    if order then
        ns.SetStatus("Not bought: " .. reason)
        ns.Fire("COMMODITY_DONE", false, order, reason)
    end
end

ns.On("COMMODITY_PRICE_UPDATED", function(unitPrice, total)
    local order = B.commodity
    if not order or order.confirmed then
        return
    end
    if total > order.total then
        C_AuctionHouse.CancelCommoditiesPurchase()
        B.CommodityFailed(("it now costs %s, not %s"):format(M.Plain(total), M.Plain(order.total)))
        return
    end
    order.confirmed = true
    order.paid = total
    C_AuctionHouse.ConfirmCommoditiesPurchase(order.itemID, order.qty)
end)

ns.On("COMMODITY_PRICE_UNAVAILABLE", function()
    if B.commodity then
        C_AuctionHouse.CancelCommoditiesPurchase()
        B.CommodityFailed("the stock changed")
    end
end)

ns.On("COMMODITY_PURCHASE_FAILED", function()
    B.late = nil
    B.CommodityFailed("the purchase failed")
end)

ns.On("COMMODITY_PURCHASE_SUCCEEDED", function()
    local order = B.commodity and B.commodity.confirmed and B.commodity or B.late
    if not order then
        return
    end
    if order == B.late then
        B.late = nil
    else
        B.commodity = nil
        ns.Queue.Release()
    end
    ns.Ledger.Bought({
        key = S.Key(order.itemID, ""), itemID = order.itemID, price = order.paid or order.total, qty = order.qty,
        src = order.src, sell = order.sell,
        margin = order.vendor and order.vendor * order.qty - (order.paid or order.total) or nil,
    })
    ns.SetStatus(("Bought %d %s for %s"):format(order.qty, ns.Items.DisplayName(order.itemID), M.Plain(order.paid or order.total)))
    ns.Fire("COMMODITY_DONE", true, order)
end)

ns.Listen("LOADED", function()
    C_Timer.NewTicker(1, function()
        local now = GetTime()
        if B.pending and now - B.pending.sent > 12 then
            Settle(B.pending, false, "no answer yet. Check your mail before buying it again")
        end
        if B.commodity and now - B.commodity.sent > 15 then
            if B.commodity.confirmed then
                B.late = B.commodity
            else
                C_AuctionHouse.CancelCommoditiesPurchase()
            end
            B.CommodityFailed("no answer yet. Check your mail before buying it again")
        end
        if B.late and now - B.late.sent > 75 then
            B.late = nil
        end
        for auctionID, check in pairs(B.sent) do
            if now - check.sent > 300 then
                B.sent[auctionID] = nil
            end
        end
        if B.checked and now - B.checked.time > 30 then
            B.checked = nil
            ns.Queue.Release()
            ns.Fire("CHECKED", nil)
        end
    end)
end)

ns.Listen("AH_CLOSED", function()
    B.checked, B.pending = nil, nil
    if B.commodity then
        B.late = B.commodity.confirmed and B.commodity or nil
        B.CommodityFailed("the auction house closed")
    end
end)
