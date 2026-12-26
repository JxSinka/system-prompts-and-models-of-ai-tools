-- Every purchase and sale, so the Post tab knows costs and the profit figures are real.
local _, ns = ...

local G = { owned = {}, soldPending = {}, session = {} }
ns.Ledger = G

local M, S = ns.Math, ns.Suffix

-- This login's purchases, by where they came from.
function G.Session(src)
    local session = G.session[src]
    if not session then
        session = { bought = 0, spent = 0, resale = 0, margin = 0 }
        G.session[src] = session
    end
    return session
end

local function Today()
    return date("%Y-%m-%d")
end

function G.Day()
    local days = ns.market.days
    local id = Today()
    if not days[id] then
        days[id] = { spent = 0, sold = 0, bought = 0, sales = 0, start = GetMoney() }
    end
    return days[id]
end

-- src: suffix, dip, vendor, disenchant
function G.Bought(purchase)
    local record = {
        key = purchase.key, itemID = purchase.itemID, price = purchase.price, qty = purchase.qty or 1,
        left = purchase.qty or 1, src = purchase.src, t = ns.Now(), auctionID = purchase.auctionID,
        sell = purchase.sell,
    }
    table.insert(ns.market.buys, record)
    local day = G.Day()
    day.spent = day.spent + record.price
    day.bought = day.bought + record.qty
    local session = G.Session(record.src)
    session.bought = session.bought + record.qty
    session.spent = session.spent + record.price
    session.margin = session.margin + (purchase.margin or 0)
    if purchase.sell then
        session.resale = session.resale + M.Net(purchase.sell * record.qty) - record.price
    end
    -- Keep finished records for the last 500 purchases only.
    if #ns.market.buys > 500 then
        for index, old in ipairs(ns.market.buys) do
            if old.left <= 0 then
                table.remove(ns.market.buys, index)
                break
            end
        end
    end
    ns.Fire("LEDGER")
    return record
end

function G.BoughtAuction(auctionID)
    for index = #ns.market.buys, 1, -1 do
        if ns.market.buys[index].auctionID == auctionID then
            return true
        end
    end
    return false
end

-- Bought to sell on. Things bought to vendor, disenchant or use never set a resale cost.
G.RESALE = { suffix = true, dip = true }

local owed -- deposits still needed to list what we hold
local holdings -- key -> units, rebuilt after the ledger or our listings change
local summary -- totals over everything unsold, asked for once per name in a scan

local function Holdings()
    local held, listed = {}, {}
    for _, record in ipairs(ns.market.buys) do
        if record.left > 0 and G.RESALE[record.src] then
            held[record.key] = (held[record.key] or 0) + record.left
        end
    end
    for _, auction in ipairs(G.owned) do
        listed[auction.key] = (listed[auction.key] or 0) + auction.quantity
    end
    for key, units in pairs(listed) do
        held[key] = math.max(held[key] or 0, units)
    end
    return held
end

-- Copies of one name we hold: bought and not sold yet, or listed by us.
function G.Own(itemID, suffixName)
    holdings = holdings or Holdings()
    return holdings[S.Key(itemID, suffixName)] or 0
end

-- Gold that has to stay in the purse to list gear already bought.
function G.OwedDeposits()
    if not owed then
        owed = 0
        local listed = {}
        for _, auction in ipairs(G.owned) do
            listed[auction.key] = (listed[auction.key] or 0) + auction.quantity
        end
        for _, record in ipairs(ns.market.buys) do
            if record.src == "suffix" and record.left > 0 then
                if (listed[record.key] or 0) > 0 then
                    listed[record.key] = listed[record.key] - 1
                else
                    owed = owed + ns.Scan.Deposit(record.itemID)
                end
            end
        end
    end
    return owed
end

-- For things worn, disenchanted, vendored or given away: they no longer count as held.
function G.Forget(key)
    local units = 0
    for _, record in ipairs(ns.market.buys) do
        if record.key == key then
            units = units + record.left
            record.left = 0
        end
    end
    ns.Fire("LEDGER")
    return units
end

local function Forget()
    holdings, owed, summary = nil, nil, nil
end
ns.Listen("LEDGER", Forget)
ns.Listen("OWNED", Forget)

-- What a unit still held cost, where it came from and how many there are. Bought at several prices,
-- it returns the highest: an average would let the dear one go at a loss.
function G.Cost(key)
    local units, cost, src = 0, 0, nil
    local others, otherCost, otherSrc = 0, 0, nil
    for _, record in ipairs(ns.market.buys) do
        if record.key == key and record.left > 0 then
            local each = record.price / record.qty
            if G.RESALE[record.src] then
                units, cost, src = units + record.left, math.max(cost, each), record.src
            else
                others, otherCost, otherSrc = others + record.left, math.max(otherCost, each), record.src
            end
        end
    end
    if units == 0 then
        units, cost, src = others, otherCost, otherSrc
    end
    if units == 0 then
        return nil
    end
    return math.ceil(cost - 1e-6), src, units
end

-- Gold tied up in unsold units bought to resell, and when the newest of them was bought.
function G.HeldCost(key)
    local cost, newest = 0, nil
    for _, record in ipairs(ns.market.buys) do
        if record.key == key and record.left > 0 and G.RESALE[record.src] then
            cost = cost + record.price / record.qty * record.left
            newest = math.max(newest or record.t, record.t)
        end
    end
    return math.floor(cost), newest
end

-- Takes units out of the oldest purchases. Returns their cost, or nil when we never bought any.
function G.Consume(key, quantity, src)
    local cost, found = 0, false
    for _, record in ipairs(ns.market.buys) do
        if quantity <= 0 then
            break
        end
        if record.key == key and record.left > 0 and (not src or record.src == src) then
            local take = math.min(quantity, record.left)
            cost = cost + record.price / record.qty * take
            record.left = record.left - take
            quantity = quantity - take
            found = true
        end
    end
    return found and math.floor(cost + 0.5) or nil
end

-- Our listings, keyed by auction ID.
function G.Posted(auctionID, info)
    ns.market.posted[auctionID] = info
end

-- Adds a new listing right away, so nothing has to wait for the next read of the auction list.
function G.Listed(auctionID, info, timeLeft)
    G.Posted(auctionID, info)
    local itemID, suffixName = S.ParseKey(info.key)
    table.insert(G.owned, {
        auctionID = auctionID, key = info.key, itemID = itemID, suffix = suffixName or "",
        itemKey = C_AuctionHouse.MakeItemKey(itemID, 0, 0, 0), price = info.unit, total = info.unit * info.qty,
        quantity = info.qty, timeLeft = timeLeft,
    })
    ns.Fire("LEDGER")
end

-- A cancelled listing. Units that sold before the cancel still have a mail to come.
function G.Removed(auctionID)
    if not ns.market then
        return
    end
    local record = ns.market.posted[auctionID]
    local back = record and record.qty or 0
    for index, auction in ipairs(G.owned) do
        if auction.auctionID == auctionID then
            back = math.min(back, auction.quantity)
            table.remove(G.owned, index)
            break
        end
    end
    if record then
        record.qty = record.qty - back
        if record.qty > 0 or (record.unmailed or 0) > 0 then
            record.cancelled = true
        else
            ns.market.posted[auctionID] = nil
        end
    end
    ns.Fire("LEDGER")
end

-- Units of each name we bought that are neither sold nor listed. Anything beyond that in the bags is
-- the player's own. Empty until the auction list has been read: a listed copy must not make the
-- player's own look bought.
function G.Unlisted()
    local left = {}
    if not G.loaded then
        return left
    end
    for _, record in ipairs(ns.market.buys) do
        if record.left > 0 and not left[record.key] then
            local _, _, units = G.Cost(record.key)
            left[record.key] = units
        end
    end
    local function Take(key, units)
        if left[key] then
            left[key] = left[key] - units
        end
    end
    for _, auction in ipairs(G.owned) do
        -- Our record also holds the units already sold whose mail is unread.
        local record = ns.market.posted[auction.auctionID]
        Take(auction.key, record and math.max(record.qty, auction.quantity) or auction.quantity)
    end
    for _, record in pairs(ns.market.posted) do
        if record.cancelled then
            Take(record.key, record.qty)
        end
    end
    return left
end

-- `quantity` units of a listing of ours sold for `price` in all. A listing keeps two counts: qty, the
-- units not sold yet, and unmailed, those seen sold in the auction list whose mail is still to come.
-- Commodities sell in parts, one mail each.
function G.Sold(auctionID, price, quantity, fromMail)
    local record = ns.market.posted[auctionID]
    if not record or record.qty <= 0 then
        return false
    end
    if quantity > record.qty then
        -- Part of it was already counted from the mail.
        price = M.Round(price * record.qty / quantity)
        quantity = record.qty
    end
    record.qty = record.qty - quantity
    if not fromMail then
        -- The auction list shows a sale once, when the whole listing is done.
        record.qty, record.unmailed = 0, quantity
    end
    local itemID, suffixName = S.ParseKey(record.key)
    local unit = math.floor(price / math.max(1, quantity))
    if suffixName then
        ns.Market.AddSale(record.key, unit, true)
    end
    local cost = G.Consume(record.key, quantity)
    local net = M.Net(price)
    local day = G.Day()
    day.sold = day.sold + net
    day.sales = day.sales + 1
    -- The deposit comes back with a sale, so it does not count against the profit.
    day.profit = (day.profit or 0) + net - (cost or 0)
    ns.Print("Sold %s for %s%s", ns.Items.ColoredName(itemID, suffixName), M.Coins(net),
        cost and (", profit " .. M.Coins(net - cost, nil, true)) or "")
    ns.Fire("LEDGER")
    return true
end

-- The name the sale mail will use.
function G.NameOf(link, itemID, suffixName)
    local name = link and S.NameFromLink(link)
    return name and name ~= "" and name or ns.Items.DisplayName(itemID, suffixName)
end

-- Reads Blizzard's list of our auctions. Sold ones stay on it until their gold is mailed.
local rereads = 0

function G.ReadOwned()
    local loading = false
    G.owned, G.soldPending = {}, {}
    for _, info in ipairs(C_AuctionHouse.GetOwnedAuctions()) do
        local suffixName, itemID
        if info.itemLink then
            suffixName, itemID = ns.Items.SuffixFromLink(info.itemLink)
        end
        itemID = itemID or info.itemKey.itemID
        suffixName = suffixName or ns.Items.SuffixName(info.itemKey)
        local record = ns.market.posted[info.auctionID]
        if not suffixName and record then
            suffixName = select(2, S.ParseKey(record.key)) or ""
        end
        -- Filing it under the wrong name would stick, so an item still loading waits for the next read.
        local known = suffixName ~= nil
        loading = loading or not known
        suffixName = suffixName or ""
        local key = S.Key(itemID, suffixName)
        local unit = info.buyoutAmount or info.bidAmount or 0
        -- For a commodity stack the game gives the price of one unit, as far as anyone has written
        -- down. Our own posting record settles it when there is one.
        if record and record.unit and info.quantity > 1 and unit == record.unit * info.quantity then
            unit = record.unit
        end
        local isSold = info.status == (Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1)
        if not record and known then
            G.Posted(info.auctionID, {
                key = key, unit = unit, qty = info.quantity, t = ns.Now(), name = G.NameOf(info.itemLink, itemID, suffixName),
            })
        end
        local auction = {
            auctionID = info.auctionID, key = key, itemID = itemID, suffix = suffixName, itemKey = info.itemKey,
            price = unit, total = unit * info.quantity, quantity = info.quantity, timeLeft = info.timeLeftSeconds,
        }
        if isSold then
            table.insert(G.soldPending, auction)
            G.Sold(info.auctionID, auction.total, info.quantity)
        else
            table.insert(G.owned, auction)
        end
    end
    if loading and rereads < 10 then
        rereads = rereads + 1
        C_Timer.After(1, G.ReadOwned)
        G.loaded = false
    else
        rereads = 0
        G.read = true
        G.loaded = C_AuctionHouse.HasFullOwnedAuctionResults()
    end
    ns.Fire("OWNED")
end

ns.Listen("AH_CLOSED", function()
    G.loaded, G.read = false, false
end)

function G.QueryOwned(front, done)
    ns.Queue.Clear("owned")
    ns.Queue.Push({
        group = "owned", name = "your auctions", front = front, retries = 1,
        done = function(ok)
            if not ok and G.read and not G.loaded then
                -- The client never called the list complete. What it did send will have to do.
                G.loaded = true
                ns.Fire("OWNED")
            end
            if done then
                done(ok)
            end
        end,
        send = function()
            C_AuctionHouse.QueryOwnedAuctions({})
        end,
        events = {
            OWNED_AUCTIONS_UPDATED = C_AuctionHouse.HasFullOwnedAuctionResults,
        },
    })
end

ns.On("OWNED_AUCTIONS_UPDATED", function()
    if ns.market then
        G.ReadOwned()
    end
end)

function G.Totals()
    local listed, sold, listedCount, soldCount = 0, 0, 0, 0
    for _, auction in ipairs(G.owned) do
        listed = listed + auction.total
        listedCount = listedCount + 1
    end
    for _, auction in ipairs(G.soldPending) do
        sold = sold + M.Net(auction.total)
        soldCount = soldCount + 1
    end
    return soldCount, sold, listedCount, listed
end

-- Sales made while logged out arrive as mail. The invoice has the item's name and price but no
-- link, so it is matched by name and price: first to a sale the auction list already showed, which is
-- then ticked off, else to an open listing.
local function MatchInvoice(index)
    local kind, itemName, _, bid, buyout, _, _, _, _, _, count = GetInboxInvoiceInfo(index)
    if kind ~= "seller" or not itemName then
        return
    end
    local price = bid and bid > 0 and bid or buyout or 0
    local best, bestUnits
    for auctionID, record in pairs(ns.market.posted) do
        -- The mail may leave the suffix off, so the plain name with the right price counts too.
        local item = ns.Items.Get((S.ParseKey(record.key)))
        if (record.name == itemName or item and item.n == itemName) and record.unit > 0 then
            local units = (count or 0) > 0 and count or math.max(1, M.Round(price / record.unit))
            if math.abs(record.unit * units - price) <= 1 then
                if (record.unmailed or 0) >= units then
                    record.unmailed = record.unmailed - units
                    return
                elseif record.qty >= units and (not best or record.t < ns.market.posted[best].t) then
                    best, bestUnits = auctionID, units
                end
            end
        end
    end
    if best then
        G.Sold(best, price, bestUnits, true)
    end
end

local function ReadMail(index)
    if ns.market and index then
        pcall(MatchInvoice, index)
    end
end

ns.Listen("LOADED", function()
    -- Matching when the money is taken, rather than when the inbox opens, counts each mail once.
    if TakeInboxMoney then
        hooksecurefunc("TakeInboxMoney", ReadMail)
    end
    if AutoLootMailItem then
        hooksecurefunc("AutoLootMailItem", ReadMail)
    end
    -- Mail waits up to 30 days, but a listing itself lasts one at most.
    local now = ns.Now()
    for auctionID, record in pairs(ns.market.posted) do
        if now - (record.t or 0) > 32 * 86400 then
            ns.market.posted[auctionID] = nil
        end
    end
    -- Things bought to vendor, disenchant or use are gone after a few days, whatever became of them.
    for _, record in ipairs(ns.market.buys) do
        local age = now - record.t
        if not G.RESALE[record.src] and age > 3 * 86400 or age > 60 * 86400 then
            record.left = 0
        end
    end
end)

-- Profit already banked plus what is still out there, for /sflip stats.
function G.Summary()
    if summary then
        return summary
    end
    local open, openCost, gearCost = 0, 0, 0
    for _, record in ipairs(ns.market.buys) do
        if record.left > 0 then
            open = open + record.left
            openCost = openCost + record.price / record.qty * record.left
            if record.src == "suffix" then
                gearCost = gearCost + record.price / record.qty * record.left
            end
        end
    end
    summary = { open = open, openCost = math.floor(openCost), gearCost = math.floor(gearCost), days = ns.market.days }
    return summary
end
