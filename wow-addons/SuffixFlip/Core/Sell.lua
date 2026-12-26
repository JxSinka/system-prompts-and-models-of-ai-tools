-- Posting and cancelling. Prices follow the video's rules: ask what the suffix sells for, go 1c
-- under a cheaper copy while the profit you require holds, and hold the item back when it doesn't.
local _, ns = ...

local P = { rows = {}, copies = {} }
ns.Sell = P

local M, S = ns.Math, ns.Suffix

P.pending = nil
P.FRESH = 300

-- copies = { [auctionID] = { suffix, buyout, expires, owner, mine } }
function P.SplitCopies(copies, suffixName)
    local lowest, count, mine, mineLowest = nil, 0, 0, nil
    for _, auction in pairs(copies or {}) do
        if auction[1] == suffixName then
            if auction[5] then
                mine = mine + 1
                mineLowest = math.min(mineLowest or auction[2], auction[2])
            else
                count = count + 1
                lowest = math.min(lowest or auction[2], auction[2])
            end
        end
    end
    return lowest, count, mine, mineLowest
end

-- row = { cost, src, vendor }, value = Market.Value(), copies as above. Returns
-- { price, why, hold, undercut }. hold means it should stay in the bag for now.
function P.PriceGear(row, value, copies, set)
    local lowest, _, mine, mineLowest = P.SplitCopies(copies, row.suffix)
    -- After a day in hand any fair profit beats another deposit.
    local floorPct = row.late and math.min(set.latePct, set.minProfitPct) or set.minProfitPct
    local floorPrice = row.cost and M.FloorPrice(row.cost, floorPct) or 0
    -- One copy too cheap to follow will sell first; list at the market behind it. Two or more
    -- mean the market has moved, and the item waits.
    local under, above = 0, nil
    for _, auction in pairs(copies or {}) do
        if auction[1] == row.suffix and not auction[5] then
            if auction[2] - 1 < floorPrice then
                under = under + 1
            else
                above = math.min(above or auction[2], auction[2])
            end
        end
    end
    local behind = under == 1
    if behind then
        lowest = above
    end
    local price, why
    if row.src == "vendor" then
        return { hold = true, why = "bought for a vendor" }
    elseif row.src == "disenchant" then
        return { hold = true, why = "bought to disenchant" }
    end
    if value and value.lastOwn then
        price, why = math.floor(value.lastOwn * 1.05), "last sale +5%"
        if value.src == "sold" and value.price > price then
            price, why = value.price, "suffix price"
        end
    elseif value and value.src ~= "est" then
        price, why = value.price, value.src == "few" and "few sales seen" or "suffix price"
    elseif value then
        -- The haircut protects purchases. Asking costs nothing, so ask the full estimate.
        price, why = value.full or value.price, "estimated price"
    elseif row.cost then
        price, why = M.FloorPrice(row.cost, math.max(100, set.minProfitPct)), "start price"
    elseif lowest then
        price, why = lowest, "match the lowest"
    else
        return { hold = true, why = "no price known" }
    end
    local guessed = not value or value.src == "est"
    if price < floorPrice then
        price, why, guessed = floorPrice, ("cost +%d%%"):format(floorPct), true
    end
    -- When the price is a guess and copies are listed higher, don't undercut them by more than needed.
    if guessed and lowest and lowest - 1 > price then
        price = math.min(lowest - 1, math.floor(price * 1.5))
        why = price == lowest - 1 and "1c under copy" or why .. ", copies higher"
    end
    if mine > 0 and mine >= set.maxOwn then
        return { price = price, hold = true, why = ("%d listed at %s"):format(mine, M.Plain(mineLowest, 2)) }
    elseif mineLowest and mineLowest < price and mineLowest >= floorPrice then
        price, why = mineLowest, "same as your copy"
    end
    local undercut = false
    if lowest and lowest - 1 < price then
        if lowest - 1 < floorPrice then
            return { price = floorPrice, hold = true, why = "held, copy at " .. M.Plain(lowest, 2) }
        end
        price, why, undercut = lowest - 1, "1c under copy", true
    end
    if behind then
        why = "at market, copy under"
    end
    -- The minimum is for your own things. What the addon bought has its deposit at stake already.
    if price < set.gearMinPrice and not row.cost then
        return { price = price, hold = true, why = "under your gear minimum" }
    elseif row.vendor and row.vendor > 0 and M.Net(price) <= row.vendor then
        return { price = price, hold = true, why = "a vendor pays " .. M.Plain(row.vendor) }
    end
    return { price = price, why = why, undercut = undercut }
end

function P.PriceCommodity(row, tiers, set)
    if row.src == "vendor" then
        return { hold = true, why = "bought for a vendor" }
    end
    local price, ahead, how = ns.Dip.ResalePrice(row.itemID, tiers, set.dipPriceHours)
    local alone
    if not price then
        local usual = ns.Market.Usual(row.itemID)
        price = usual or row.cost and M.FloorPrice(row.cost, math.max(100, set.minProfitPct))
        alone = usual and "none listed, usual price" or "none listed, start price"
        if not price then
            return { hold = true, why = "none listed to compare" }
        end
    end
    if row.cost and not alone and not ns.Market.Usual(row.itemID) and price > row.cost * 10 then
        price = math.floor(row.cost * 10) -- only silly listings are left to compare with
    end
    local why = alone or how == "flow" and ("%d ahead, sells in ~%dh"):format(ahead, set.dipPriceHours)
        or how == "lowest" and "match the lowest" or ("%d ahead (guess)"):format(ahead)
    if row.cost and M.Net(price * row.qty) <= row.cost * row.qty then
        return { price = price, hold = true, why = "at a loss now" }
    elseif row.vendor and M.Net(price * row.qty) <= row.vendor * row.qty then
        return { price = price, hold = true, why = "a vendor pays " .. M.Plain(row.vendor) }
    end
    return { price = price, why = why }
end

function P.Duration(row, undercut, set)
    local duration = row.commodity and set.dipDuration or set.gearDuration
    if undercut and not row.commodity then
        duration = math.max(1, duration - set.shorten)
    end
    return duration
end

local function LastBag()
    return NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
end

local function Location(row)
    local location = ItemLocation:CreateFromBagAndSlot(row.bag, row.slot)
    if not C_Item.DoesItemExist(location) then
        return nil
    end
    local info = C_Container.GetContainerItemInfo(row.bag, row.slot)
    if not info or info.itemID ~= row.itemID or not row.commodity and info.hyperlink ~= row.link then
        return nil
    end
    return location
end
P.Location = Location

local bagTries = 0

function P.ScanBags()
    local bought, loading = ns.Ledger.Unlisted(), false
    local old = {}
    for _, row in ipairs(P.rows) do
        old[row.id] = row
    end
    local rows, byCommodity = {}, {}
    for bag = 0, LastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and not info.isBound and not info.isLocked and info.hyperlink then
                local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
                if C_AuctionHouse.IsSellItemValid(location, false) then
                    local suffixName, itemID = ns.Items.SuffixFromLink(info.hyperlink)
                    itemID = itemID or info.itemID
                    local item = ns.Items.Get(itemID)
                    local status = C_AuctionHouse.GetItemCommodityStatus(location)
                    local commodity = status == Enum.ItemCommodityStatus.Commodity
                    local key = S.Key(itemID, suffixName)
                    local cost, src = ns.Ledger.Cost(key)
                    local _, newest = ns.Ledger.HeldCost(key)
                    if (bought[key] or 0) <= 0 then
                        cost, src = nil, "other"
                    elseif not commodity then
                        bought[key] = bought[key] - 1
                    end
                    if suffixName == nil or status == Enum.ItemCommodityStatus.Unknown then
                        loading = true
                    elseif commodity and byCommodity[itemID] then
                        byCommodity[itemID].qty = byCommodity[itemID].qty + info.stackCount
                    elseif ns.set.showFrom[src] then
                        local row = {
                            id = commodity and "c" .. itemID or bag .. ":" .. slot .. ":" .. info.hyperlink,
                            bag = bag, slot = slot, itemID = itemID, suffix = suffixName or "", key = key,
                            link = info.hyperlink, qty = info.stackCount, commodity = commodity, cost = cost, src = src,
                            vendor = item and item.v, late = cost and newest and ns.Now() - newest > 86400 or nil,
                        }
                        local before = old[row.id]
                        if before and not before.posted then
                            row.skipped, row.userQueued = before.skipped, before.userQueued
                            row.queued = before.userQueued
                        end
                        rows[#rows + 1] = row
                        if commodity then
                            byCommodity[itemID] = row
                        end
                    end
                end
            end
        end
    end
    for _, row in ipairs(rows) do
        if row.commodity and row.src ~= "other" then
            row.qty = math.min(row.qty, bought[row.key])
        end
    end
    if loading and bagTries < 10 then
        bagTries = bagTries + 1
        C_Timer.After(1, P.ScanBags)
    elseif not loading then
        bagTries = 0
    end
    -- What we bought comes first and gets priced first.
    for index, row in ipairs(rows) do
        row.order = (row.src == "other" and 1000 or 0) + index
    end
    table.sort(rows, function(a, b) return a.order < b.order end)
    P.rows = rows
    P.bagsAt = ns.Now()
    P.PriceAll()
    ns.Fire("POST")
end

function P.Reprice(row)
    local plan
    if row.commodity then
        local data = ns.Dip.data[row.itemID]
        if not data or GetTime() - data.t > P.FRESH then
            row.waiting = true
            return
        end
        row.pricedAt = data.t
        plan = P.PriceCommodity(row, data.tiers, ns.set)
    else
        local snap = ns.market.snap[row.itemID]
        if not snap or ns.Now() - snap.t > P.FRESH then
            row.waiting = true
            return
        end
        row.pricedAt = GetTime() - (ns.Now() - snap.t)
        plan = P.PriceGear(row, ns.Market.Value(row.itemID, row.suffix), snap.a, ns.set)
    end
    row.waiting = nil
    row.price, row.why, row.hold, row.undercut = P.Coin(plan.price), plan.why, plan.hold, plan.undercut
    if row.userQueued ~= nil then
        row.queued = row.userQueued
    else
        -- Things you did not buy here stay unticked, so your own gear never gets listed by accident.
        row.queued = not row.hold and not row.failed and row.src ~= "other"
    end
    row.duration = P.Duration(row, row.undercut, ns.set)
end

-- Applies changed rules to the auctions already checked.
function P.RejudgeOwned()
    for _, row in ipairs(P.cancelRows) do
        if not row.waiting and not row.cancelled then
            P.JudgeRow(row)
        end
    end
    ns.Fire("CANCEL")
end

-- Prices every row, asking the server once per item for fresh competition.
function P.PriceAll()
    ns.Queue.Clear("post")
    local asked = {}
    -- Each search jumps the queue, so the last one pushed goes first.
    for index = #P.rows, 1, -1 do
        local row = P.rows[index]
        P.Reprice(row)
        if row.waiting and not asked[row.itemID] then
            asked[row.itemID] = true
            local itemID = row.itemID
            local function Done(ok, tiers, own)
                if ok and row.commodity then
                    ns.Dip.Received(itemID, tiers, own)
                end
                for _, other in ipairs(P.rows) do
                    if other.itemID == itemID then
                        if ok then
                            P.Reprice(other)
                        else
                            other.waiting, other.hold, other.why = nil, true, "no answer, rescan"
                        end
                    end
                end
                ns.Fire("POST")
            end
            if row.commodity then
                ns.Buy.SearchCommodity(itemID, "post", true, Done)
            else
                ns.Learn.SearchCopies(itemID, "post", true, Done)
            end
        end
    end
end

function P.Next()
    for _, row in ipairs(P.rows) do
        if row.queued and not row.waiting and not row.posted and not row.skipped and row.price then
            return row
        end
    end
end

local function DepositFor(row, location, duration, quantity)
    if row.commodity then
        return C_AuctionHouse.CalculateCommodityDeposit(row.itemID, duration, quantity) or 0
    end
    return C_AuctionHouse.CalculateItemDeposit(location, duration, 1) or 0
end

-- The longest listing up to the chosen one that the purse can pay the deposit for.
-- Returns duration, deposit; duration is nil when even two hours is too dear.
function P.Afford(row, location, quantity)
    local wanted = row.duration or ns.set.dipDuration
    local deposit
    for duration = wanted, 1, -1 do
        deposit = DepositFor(row, location, duration, quantity)
        if deposit <= GetMoney() then
            return duration, deposit
        end
    end
    return nil, deposit
end

-- Some clients only take whole silver, as Blizzard's own price boxes check.
local function Coin(price)
    if price and not C_AuctionHouse.SupportsCopperValues() then
        return math.max(100, math.floor(price / 100) * 100)
    end
    return price
end
P.Coin = Coin

-- Must run inside a click. The second click confirms when the game asks for confirmation.
function P.Post(row, price, quantity)
    if P.pending and P.pending.needsConfirm then
        local again = P.pending
        -- The confirm call lists whatever sits in that slot now.
        if not Location(again.row) or GetTime() - again.sent > 30 then
            P.pending = nil
            ns.Fire("POST")
            return false, "that took too long or the item moved, press Rescan Bags"
        end
        again.needsConfirm = false
        again.sent = GetTime()
        if again.row.commodity then
            C_AuctionHouse.ConfirmPostCommodity(again.location, again.duration, again.qty, again.unit)
        else
            C_AuctionHouse.ConfirmPostItem(again.location, again.duration, 1, nil, again.unit)
        end
        return true
    end
    if P.pending then
        return false, "still posting the last one"
    end
    if not ns.Queue.Ready() then
        return false, "the auction house is busy, click again"
    end
    local location = Location(row)
    if not location then
        return false, "that item moved, press Rescan bags"
    end
    if not price and GetTime() - (row.pricedAt or 0) > P.FRESH then
        P.PriceAll()
        return false, "prices were old, checking again"
    end
    price = Coin(price or row.price)
    quantity = quantity or row.commodity and row.qty or 1
    local duration, deposit = P.Afford(row, location, quantity)
    if not duration then
        return false, "you can't afford the deposit of " .. M.Plain(deposit)
    end
    if not row.commodity then
        ns.Scan.LearnDeposit(duration, deposit, row.vendor)
    end
    P.pending = { row = row, unit = price, qty = quantity, duration = duration, location = location, sent = GetTime(), deposit = deposit }
    local needsConfirm
    if row.commodity then
        needsConfirm = C_AuctionHouse.PostCommodity(location, duration, quantity, price)
    else
        needsConfirm = C_AuctionHouse.PostItem(location, duration, 1, nil, price)
    end
    if needsConfirm then
        P.pending.needsConfirm = true
        ns.SetStatus("The game wants this post confirmed. Click Confirm.")
    else
        ns.SetStatus("Posting " .. ns.Items.DisplayName(row.itemID, row.suffix) .. "...")
    end
    ns.Fire("POST")
    return true
end

-- Drops a post the game wants confirmed.
function P.Forget(expired)
    if P.pending and P.pending.needsConfirm then
        P.pending.row.skipped = not expired or nil
        P.pending = nil
        ns.SetStatus("Not posted.")
        ns.Fire("POST")
    end
end

-- Blizzard's window answers this event too, with a popup whose Accept button only knows about posts
-- made on its own Sell tab, over a layer that blocks our Confirm button.
ns.On("AUCTION_HOUSE_POST_WARNING", function()
    if P.pending then
        P.pending.needsConfirm = true
        C_Timer.After(0, function()
            StaticPopup_Hide("AUCTION_HOUSE_POST_WARNING")
        end)
        ns.SetStatus("The game wants this post confirmed. Click Confirm.")
        ns.Fire("POST")
    end
end)

local function PostFailed(reason)
    if P.pending then
        P.pending.row.queued, P.pending.row.userQueued, P.pending.row.failed = false, nil, true
        P.pending.row.why = reason
        P.pending = nil
        ns.SetStatus("Not posted: " .. reason)
        ns.Fire("POST")
    end
end

ns.On("AUCTION_HOUSE_AUCTION_CREATED", function(auctionID)
    local pending = P.pending
    if not pending or pending.needsConfirm then
        return -- made on Blizzard's own Sell tab
    end
    P.pending = nil
    local row = pending.row
    row.posted, row.postedAt = true, pending.unit
    if auctionID then
        local seconds = ({ 7200, 28800, 86400 })[pending.duration]
        ns.Ledger.Listed(auctionID, {
            key = row.key, unit = pending.unit, qty = pending.qty, t = ns.Now(), deposit = pending.deposit,
            name = ns.Ledger.NameOf(row.link, row.itemID, row.suffix),
        }, seconds)
        -- The copies we know of now include this one, which counts toward "Own at most".
        local snap = not row.commodity and ns.market.snap[row.itemID]
        if snap then
            snap.a[auctionID] = { row.suffix, pending.unit, ns.Now() + seconds, "", 1, 0 }
            for _, other in ipairs(P.rows) do
                if other.itemID == row.itemID and not other.posted then
                    P.Reprice(other)
                end
            end
        end
    end
    if row.commodity and pending.qty < row.qty then
        row.posted = nil
        row.qty = row.qty - pending.qty
    end
    ns.SetStatus("Posted " .. ns.Items.DisplayName(row.itemID, row.suffix) .. " at " .. M.Plain(pending.unit))
    ns.Fire("POST")
    P.refreshOwned = GetTime() + 3
end)

ns.On("AUCTION_HOUSE_POST_ERROR", function()
    PostFailed("the game refused the post")
end)

ns.On("AUCTION_HOUSE_SHOW_ERROR", function(errorID)
    -- An error can belong to a purchase or a cancel that is still under way.
    if P.pending and not P.pending.needsConfirm and not ns.Buy.pending and not P.cancelling then
        PostFailed("error " .. tostring(errorID))
    elseif P.cancelling and not ns.Buy.pending and (not P.pending or P.pending.needsConfirm) then
        P.CancelFailed("the game refused, error " .. tostring(errorID))
    end
end)

ns.Listen("LOADED", function()
    C_Timer.NewTicker(1, function()
        if P.pending and not P.pending.needsConfirm and GetTime() - P.pending.sent > 12 then
            PostFailed("no answer, rescan bags")
        end
        if P.pending and P.pending.needsConfirm and GetTime() - P.pending.sent > 30 then
            P.Forget(true)
        end
        if P.cancelling and GetTime() - P.cancelling.sentAt > 8 then
            P.CancelFailed("no answer, check again")
        end
        if P.refreshOwned and GetTime() > P.refreshOwned and ns.atAuctionHouse then
            P.refreshOwned = nil
            ns.Ledger.QueryOwned()
        end
    end)
end)

ns.Listen("AH_CLOSED", function()
    P.pending, P.cancelling = nil, nil
end)

--------------------------------------------------------------------------------------------------
-- Cancelling

P.cancelRows = {}

-- auction = { price, cost }, lowest = cheapest other copy. Returns advice, reason.
-- newerTie: someone listed at our price after us, and the video's author finds theirs sells first.
-- recent: this name was cancelled within the last day. Chasing every undercut costs a deposit each
-- time, and in a simulated week it cost more than the extra sales brought in.
function P.JudgeCancel(auction, lowest, set, cancelCost, deposit, newerTie, recent)
    if not lowest then
        return "keep", "only copy"
    elseif lowest > auction.price then
        return "keep", "cheapest"
    elseif lowest == auction.price then
        if not newerTie or not set.cancelTied then
            return "keep", newerTie and "tied, theirs newer" or "tied"
        end
    elseif (auction.price - lowest) / auction.price * 100 < set.cancelIgnorePct then
        return "keep", ("undercut under %d%%"):format(set.cancelIgnorePct)
    end
    local floorPrice = auction.cost and M.FloorPrice(auction.cost, set.minProfitPct) or 0
    local lost = (deposit or 0) + (cancelCost or 0)
    local each = lost / math.max(1, auction.quantity or 1) -- the deposit covers the stack, the price one unit
    if lowest - 1 < floorPrice or auction.cost and M.Net(lowest - 1) - each <= auction.cost then
        return "keep", "too cheap to chase"
    elseif recent then
        return "keep", "cancelled one today"
    elseif each > auction.price * set.cancelMaxLoss / 100 then
        return "keep", "would lose " .. M.Plain(lost, 2)
    end
    local given = auction.price - (lowest - 1)
    if given > auction.price * 0.5 then
        return "keep", "far below, buy it?"
    end
    return "cancel", "repost " .. M.Plain(lowest - 1, 2) .. (lost > 0 and ", lose " .. M.Plain(lost, 2) or "")
end

local function JudgeRow(row)
    local lowest, newer
    if row.commodity then
        local data = ns.Dip.data[row.itemID]
        lowest = data and data.tiers and data.tiers[1] and data.tiers[1].price
    else
        local snap = ns.market.snap[row.itemID]
        lowest = snap and P.SplitCopies(snap.a, row.suffix)
        for auctionID, copy in pairs(snap and snap.a or {}) do
            if copy[1] == row.suffix and copy[2] == row.price and not copy[5] and auctionID > row.auctionID then
                newer = true
            end
        end
    end
    row.lowest = lowest
    row.cost = ns.Ledger.Cost(row.key)
    local ok, cancelCost = pcall(C_AuctionHouse.GetCancelCost, row.auctionID)
    row.advice, row.why = P.JudgeCancel(row, lowest, ns.set, ok and cancelCost or nil,
        (ns.market.posted[row.auctionID] or {}).deposit, newer, ns.Now() - (ns.market.cancels[row.key] or 0) < 86400)
    row.waiting = nil
end

P.JudgeRow = JudgeRow

local ownedTries = 0

function P.ScanOwned()
    ns.Queue.Clear("cancel")
    local loading = false
    local rows, asked = {}, {}
    for _, auction in ipairs(ns.Ledger.owned) do
        local row = {
            auctionID = auction.auctionID, itemID = auction.itemID, suffix = auction.suffix, key = auction.key,
            price = auction.price, quantity = auction.quantity, timeLeft = auction.timeLeft, waiting = true,
        }
        row.commodity = ns.Items.IsCommodity(auction.itemKey)
        if row.commodity == nil then
            row.commodity = auction.quantity > 1
            loading = true
        end
        rows[#rows + 1] = row
    end
    P.cancelRows = rows
    if loading and ownedTries < 10 then
        ownedTries = ownedTries + 1
        C_Timer.After(1, P.ScanOwned)
        ns.Fire("CANCEL")
        return
    end
    ownedTries = 0
    for _, row in ipairs(rows) do
        if not asked[row.itemID] then
            asked[row.itemID] = true
            local itemID = row.itemID
            local snap, data = ns.market.snap[itemID], ns.Dip.data[itemID]
            local fresh
            if row.commodity then
                fresh = data and GetTime() - data.t < P.FRESH
            else
                fresh = snap and ns.Now() - snap.t < P.FRESH
            end
            local function Done(ok, tiers, own)
                if ok and row.commodity and tiers then
                    ns.Dip.Received(itemID, tiers, own)
                end
                for _, other in ipairs(rows) do
                    if other.itemID == itemID then
                        if ok then
                            JudgeRow(other)
                        else
                            other.waiting, other.advice, other.why = nil, "keep", "no answer"
                        end
                    end
                end
                ns.Fire("CANCEL")
            end
            if fresh then
                Done(true)
            elseif row.commodity then
                ns.Buy.SearchCommodity(itemID, "cancel", false, Done)
            else
                ns.Learn.SearchCopies(itemID, "cancel", false, Done)
            end
        end
    end
    ns.Fire("CANCEL")
end

function P.NextCancel()
    for _, row in ipairs(P.cancelRows) do
        if row.advice == "cancel" and not row.cancelled and not row.skipped then
            return row
        end
    end
end

-- Must run inside a click.
function P.Cancel(row)
    if P.cancelling then
        return false, "still cancelling the last one"
    end
    if not C_AuctionHouse.CanCancelAuction(row.auctionID) then
        row.why, row.advice = "can't be cancelled", "keep"
        ns.Fire("CANCEL")
        return false, "that auction can't be cancelled"
    end
    if not ns.Queue.Ready() then
        return false, "the auction house is busy, click again"
    end
    row.cancelled, row.sentAt = "sent", GetTime()
    P.cancelling = row
    C_AuctionHouse.CancelAuction(row.auctionID)
    ns.SetStatus("Cancelling " .. ns.Items.DisplayName(row.itemID, row.suffix) .. "...")
    ns.Fire("CANCEL")
    return true
end

function P.CancelFailed(reason)
    local row = P.cancelling
    P.cancelling = nil
    if row then
        row.cancelled, row.advice, row.why = nil, "keep", reason
        ns.SetStatus("Not cancelled: " .. reason)
        ns.Fire("CANCEL")
    end
end

ns.On("AUCTION_CANCELED", function(auctionID)
    if P.cancelling and P.cancelling.auctionID == auctionID then
        P.cancelling = nil
    end
    for _, row in ipairs(P.cancelRows) do
        if row.auctionID == auctionID then
            row.cancelled, row.why = "done", "cancelled, now in your mail"
            ns.market.cancels[row.key] = ns.Now()
        end
    end
    for _, auction in ipairs(ns.Ledger.owned) do
        local snap = auction.auctionID == auctionID and ns.market.snap[auction.itemID]
        if snap then
            snap.a[auctionID] = nil
        end
    end
    ns.Ledger.Removed(auctionID)
    ns.Fire("CANCEL")
end)

--------------------------------------------------------------------------------------------------
-- At a merchant: sell only what the Vendor tab bought.

function P.VendorItems()
    local items, total = {}, 0
    local left = {}
    for bag = 0, LastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and not info.isLocked and not info.isBound and not info.hasNoValue and info.hyperlink then
                local suffixName, itemID = ns.Items.SuffixFromLink(info.hyperlink)
                local key = S.Key(itemID or info.itemID, suffixName)
                if left[key] == nil then
                    left[key] = 0
                    for _, record in ipairs(ns.market.buys) do
                        if record.key == key and record.src == "vendor" then
                            left[key] = left[key] + record.left
                        end
                    end
                end
                -- Never sell a stack larger than what we bought: the rest is the player's own.
                if left[key] >= info.stackCount then
                    left[key] = left[key] - info.stackCount
                    local item = ns.Items.Get(itemID or info.itemID)
                    local value = (item and item.v or 0) * info.stackCount
                    total = total + value
                    items[#items + 1] = { bag = bag, slot = slot, key = key, qty = info.stackCount, value = value }
                end
            end
        end
    end
    return items, total
end

function P.SellToVendor()
    local items = P.VendorItems()
    local count = 0
    for _, item in ipairs(items) do
        if count >= 12 then -- one buyback page, so a mistake can be undone
            break
        end
        C_Container.UseContainerItem(item.bag, item.slot)
        local cost = ns.Ledger.Consume(item.key, item.qty, "vendor") or 0
        local day = ns.Ledger.Day()
        day.sold = day.sold + item.value
        day.profit = (day.profit or 0) + item.value - cost
        count = count + 1
    end
    ns.Fire("LEDGER")
    return count, #items - count
end
