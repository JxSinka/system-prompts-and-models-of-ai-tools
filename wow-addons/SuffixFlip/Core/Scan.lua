-- Walks the auction house through browse searches, 500 item keys a page.
--   suffix: uncommon weapons and armor, looking for names priced like the plain item
--   vendor: everything, cheapest first, until prices pass the vendor cap
--   full:   everything, for price history, dips and disenchant values
local _, ns = ...

local C = { deals = {}, vendorDeals = {}, deDeals = {}, dips = {}, stats = {}, unnamed = 0 }
ns.Scan = C

local M, S = ns.Math, ns.Suffix

local pass
local unresolved = {} -- browse rows whose item or suffix name hasn't loaded yet

local function Price() return { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } end

local function BuildQuery(mode)
    local query = { searchString = "", sorts = { Price() }, filters = {}, itemClassFilters = {} }
    if mode == "suffix" then
        query.filters = { Enum.AuctionHouseFilter.UncommonQuality }
        if ns.set.includeRare then
            table.insert(query.filters, Enum.AuctionHouseFilter.RareQuality)
        end
        query.itemClassFilters = { { classID = 2 }, { classID = 4 } }
    end
    return query
end

function C.Running()
    return pass and pass.mode
end

-- Share of the vendor price for 2, 8 and 24 hours. Corrected by the first real post of each length.
local DEPOSIT = { 0.05, 0.20, 0.60 }

function C.LearnDeposit(duration, deposit, vendorPrice)
    if vendorPrice and vendorPrice >= 100 then
        ns.db.deposits = ns.db.deposits or {}
        ns.db.deposits[duration] = deposit / vendorPrice
    end
end

-- What listing the item will cost up front. Broke flippers get stuck here: the gear is bought and
-- there is nothing left to post it with.
function C.Deposit(itemID)
    local item = ns.Items.Get(itemID)
    local duration = ns.set.gearDuration
    local share = ns.db.deposits and ns.db.deposits[duration] or DEPOSIT[duration]
    return item and math.max(1, math.floor(item.v * share)) or 0
end

-- Enough of everything owned may sit in unsold gear, and no more: a flip that waits a week is fine
-- only while there is gold left for the next one.
local function GearIsFull(buy)
    local held = ns.Ledger.Summary()
    return ns.set.maxInGear < 100 and held.gearCost + buy > (GetMoney() + held.openCost) * ns.set.maxInGear / 100
end

-- An estimate counts as Ready only when asked for, for a name worth at least twice the plain item,
-- and with a tenth of the purse at most.
local function EstimateWillDo(value, buy)
    return ns.set.trustEst and value.mult >= 2 and buy <= GetMoney() / 10
end

local function Fails(itemID, value, buy, sell, own, deposit)
    local set, fails = ns.set, {}
    if set.maxResale > 0 and sell > set.maxResale then
        fails.sell = "resale over your Post limit"
    end
    if set.maxBuy > 0 and buy > set.maxBuy then
        fails.buy = "price over your Buy limit"
    end
    if M.ProfitPct(buy, sell) < set.minProfitPct then
        fails.profit = "profit under " .. set.minProfitPct .. "%"
    elseif M.ProfitPct(buy + set.relists * C.Deposit(itemID), sell) < set.minProfitPct then
        fails.profit = ("under %d%% after %d lost deposits"):format(set.minProfitPct, set.relists)
    end
    if value.src == "est" then
        fails.sales = not EstimateWillDo(value, buy) and "estimated, no sales seen" or nil
    elseif value.count < set.minSales then
        fails.sales = ("only %d sales seen"):format(value.count)
    end
    if own >= set.maxOwn then
        fails.own = "you already hold " .. own
    end
    -- The Post tab would refuse these, so they are no deals.
    local item = ns.Items.Get(itemID)
    if sell < set.gearMinPrice then
        fails.sell = "resale under your gear minimum on the Post tab"
    elseif item and M.Net(sell) <= item.v then
        fails.sell = "a vendor pays more"
    end
    if buy > C.BuyCap() then
        fails.gold = ("over %s, your limit for one buy"):format(M.Plain(C.BuyCap(), 2))
    elseif buy + deposit > GetMoney() then
        fails.gold = "no gold left for its deposit of " .. M.Plain(deposit)
    elseif GearIsFull(buy) then
        fails.gold = ("over %d%% of your gold would sit in gear"):format(set.maxInGear)
    end
    return fails
end

-- The most one buy may cost. A small purse has to bet bigger to get started: the video's early gear
-- buys ran from 27% to 97% of his gold. Automatic is half the purse up to 2g 50s, a quarter up to
-- 12g 50s, then a tenth. It never falls as the purse grows. `held` adds gold already in the same item.
function C.BuyCap(held)
    local money = GetMoney() + (held or 0)
    local cap
    if ns.set.maxPctPerBuy > 0 then
        cap = money * ns.set.maxPctPerBuy / 100
    else
        cap = math.max(math.min(money / 2, 25000), math.min(money / 4, 125000), money / 10)
    end
    return math.min(M.Spendable(money, ns.set.reservePct), math.floor(cap))
end

-- The dearest item the vendor scan looks at.
function C.VendorCap()
    if ns.set.vendorMaxPrice > 0 then
        return ns.set.vendorMaxPrice
    end
    return math.max(1, math.min(10000, C.BuyCap()))
end

-- Prices one listing. `nextCopy` is the cheapest other copy with the same name, when known: our
-- resale has to go under it.
function C.Appraise(itemID, suffixName, buy, nextCopy)
    local value = ns.Market.Value(itemID, suffixName)
    if not value or value.price <= 0 then
        return nil
    end
    local sell, capped = value.price, false
    if nextCopy and nextCopy - 1 < sell then
        sell, capped = nextCopy - 1, true
    end
    local own = ns.Ledger.Own(itemID, suffixName)
    local fails = Fails(itemID, value, buy, sell, own, C.Deposit(itemID) + ns.Ledger.OwedDeposits())
    return {
        itemID = itemID, suffix = suffixName, buy = buy, sell = sell, capped = capped, nextCopy = nextCopy,
        value = value, own = own, profit = M.Profit(buy, sell), pct = M.ProfitPct(buy, sell),
        fails = fails, pass = next(fails) == nil,
    }
end

-- A browse row gives a key's lowest price and its count, never the second-lowest price. Checks
-- find that out, and this keeps it for half an hour so a blocked deal stays off the list.
local copies = {}

function C.RememberCopy(key, buy, nextCopy)
    copies[key] = { buy = buy, next = nextCopy, t = ns.Now() }
end

-- Prices that turned out to have no buyout behind them. Ignored for an hour, or until they change.
local gone = {}

function C.RememberGone(id, price)
    gone[id] = { price = price, t = ns.Now() }
end

local function IsGone(id, price)
    local entry = gone[id]
    return entry ~= nil and entry.price == price and ns.Now() - entry.t < 3600
end

local function DealFromEntry(itemID, suffixName, entry)
    local nextCopy = entry.p2
    local remembered = copies[S.Key(itemID, suffixName)]
    if remembered and remembered.buy == entry.p and ns.Now() - remembered.t < 1800 then
        nextCopy = math.min(nextCopy or remembered.next, remembered.next)
    end
    local deal = C.Appraise(itemID, suffixName, entry.p, nextCopy)
    if not deal then
        return nil
    end
    deal.key = S.Key(itemID, suffixName)
    deal.itemKey = C_AuctionHouse.MakeItemKey(itemID, entry.lv or 0, entry.id or 0, 0)
    deal.listed = entry.q
    deal.seen = entry.t
    return deal
end

local dealMap = {} -- key -> deal
local PlanGaps -- defined with the price ladders below
local job -- a full rebuild in progress: { keys, at, map, oldest }

local function Judge(key, entry, oldest)
    local itemID, suffixName = S.ParseKey(key)
    if not suffixName then
        return
    end
    local deal
    if entry.p and entry.q > 0 and entry.t >= oldest and not entry.mine and not IsGone(key, entry.p)
        and not C.IsSkipped(key, entry.p) then
        deal = DealFromEntry(itemID, suffixName, entry)
        if deal and (deal.pct < math.min(30, ns.set.minProfitPct / 2) or deal.profit <= 0) then
            deal = nil
        end
    end
    return deal
end

local function PublishDeals()
    local deals = {}
    for _, deal in pairs(dealMap) do
        deals[#deals + 1] = deal
    end
    table.sort(deals, function(a, b)
        if a.pct ~= b.pct then
            return a.pct > b.pct
        end
        return a.key < b.key
    end)
    C.deals = deals
    ns.Fire("DEALS")
end

local function Consider(key, entry, oldest)
    local deal = Judge(key, entry, oldest)
    dealMap[key] = deal
    if job then
        job.map[key] = deal
        job.done[key] = true
    end
end

-- Rebuilds the Suffix tab's list from everything seen in the last half hour. A busy auction house
-- has 15,000 names, so this works in slices to keep the game smooth.
local SLICE = 750

local function Step()
    local current = job
    if not current then
        return
    end
    for index = current.at, math.min(current.at + SLICE - 1, #current.keys) do
        local key = current.keys[index]
        local entry = ns.market.price[key]
        if entry and not current.done[key] then
            current.map[key] = Judge(key, entry, current.oldest)
        end
    end
    current.at = current.at + SLICE
    if current.at > #current.keys then
        dealMap, job = current.map, nil
        PublishDeals()
    else
        C_Timer.After(0, function()
            if job == current then
                Step()
            end
        end)
    end
end

function C.RefreshDeals()
    local keys, oldest = {}, ns.Now() - 1800
    for key, entry in pairs(ns.market.price) do
        if entry.t >= oldest then
            keys[#keys + 1] = key
        end
    end
    job = { keys = keys, at = 1, map = {}, done = {}, oldest = oldest }
    Step()
end

-- Re-prices one name, after a check, a purchase or a skip.
function C.RefreshDeal(key)
    local entry = ns.market.price[key]
    if entry then
        Consider(key, entry, ns.Now() - 1800)
        PublishDeals()
    end
end

local skipped = {} -- key -> price; a skipped deal comes back when its price drops

function C.Skip(key, price)
    skipped[key] = price
    C.RefreshDeal(key)
end

function C.IsSkipped(key, price)
    return skipped[key] ~= nil and price >= skipped[key]
end

local function CheckVendor(itemKey, price, quantity)
    local item = ns.Items.Get(itemKey.itemID)
    if not item then
        return false
    end
    -- One item can have several rows. They come cheapest first, so a shared ID would let a dear row
    -- wipe out a cheap one.
    local id = ("%d:%d:%d"):format(itemKey.itemID, itemKey.itemSuffix or 0, itemKey.itemLevel or 0)
    if IsGone(id, price) then
        return true
    end
    local vendorProfit = item.v - price
    if item.v > 0 and vendorProfit >= math.max(1, ns.set.vendorMinProfit) and price <= C.VendorCap() then
        C.vendorDeals[id] = {
            id = id, itemID = itemKey.itemID, suffixID = itemKey.itemSuffix or 0, itemKey = itemKey, buy = price,
            vendor = item.v, profit = vendorProfit, quantity = quantity, seen = ns.Now(),
        }
    else
        C.vendorDeals[id] = nil
    end
    local materials = ns.Items.DisenchantValue(itemKey.itemID)
    if materials and materials - price >= ns.set.disenchantMinProfit then
        C.deDeals[id] = {
            id = id, itemID = itemKey.itemID, suffixID = itemKey.itemSuffix or 0, itemKey = itemKey, buy = price,
            value = materials, profit = materials - price, seen = ns.Now(),
        }
    else
        C.deDeals[id] = nil
    end
    return true
end

-- Commodities trading well under their own running average.
local function CheckDip(itemID, entry)
    local usual = ns.Market.Usual(itemID)
    if usual and usual >= 5 and entry.p <= usual * (1 - ns.set.dipDropPct / 100) then
        C.dips[itemID] = { itemID = itemID, now = entry.p, usual = usual, listed = entry.q, seen = entry.t,
            max = M.MaxBuy(usual, ns.set.dipMargin) }
    else
        C.dips[itemID] = nil
    end
end

local touched = {} -- suffix names seen since the list was last updated

local function UpdateTouched()
    local oldest = ns.Now() - 1800
    for key, entry in pairs(touched) do
        Consider(key, entry, oldest)
    end
    touched = {}
    PublishDeals()
end

local function ProcessRow(row)
    local itemKey, price, quantity = row.itemKey, row.minPrice, row.totalQuantity
    if not itemKey or not price or price <= 0 or not quantity or quantity <= 0 then
        return true
    end
    local suffixName = ns.Items.SuffixName(itemKey)
    if suffixName == nil then
        return false
    end
    if not row.recorded then
        local entry = ns.Market.Seen(itemKey.itemID, suffixName, itemKey.itemSuffix or 0, itemKey.itemLevel or 0, price, quantity)
        -- Our own copy as the cheapest is no deal.
        if entry.p == price and entry.id == (itemKey.itemSuffix or 0) then
            entry.mine = row.containsOwnerItem and quantity == 1 or nil
        end
        row.recorded = true
        if suffixName ~= "" then
            touched[S.Key(itemKey.itemID, suffixName)] = entry
        else
            if not ns.Items.IsGear(itemKey.itemID) then
                CheckDip(itemKey.itemID, entry)
            end
        end
    end
    return CheckVendor(itemKey, price, quantity)
end

local function ProcessRows(rows, first)
    for index = first or 1, #rows do
        local row = rows[index]
        pass.items = pass.items + 1
        if row.minPrice and row.minPrice > 0 then
            pass.maxPrice = row.minPrice
        end
        if not ProcessRow(row) then
            unresolved[#unresolved + 1] = row
        end
    end
end

-- Rows whose names were still loading when their page arrived. The first scan of a fresh install has
-- thousands, so this takes a slice from the front each time, puts failures at the back, and keeps
-- going after the pass ends.
local function RetryUnresolved(limit)
    local rows = unresolved
    unresolved = {}
    for index = limit + 1, #rows do
        unresolved[#unresolved + 1] = rows[index]
    end
    local progress = false
    for index = 1, math.min(limit, #rows) do
        local row = rows[index]
        if ProcessRow(row) then
            progress = true
        else
            row.tries = (row.tries or 0) + 1
            if row.tries < 60 then
                unresolved[#unresolved + 1] = row
            else
                C.unnamed = C.unnamed + 1
            end
        end
    end
    return progress
end

ns.Listen("LOADED", function()
    C_Timer.NewTicker(0.5, function()
        if #unresolved == 0 then
            return
        end
        if RetryUnresolved(400) then
            UpdateTouched()
            ns.Fire("VENDOR")
        end
        -- The pass ended before these names were known, so price everything once more.
        if #unresolved == 0 and (not pass or pass.waiting) then
            ns.Market.LearnMultipliers()
            C.RefreshDeals()
        end
    end)
end)

local StartPass, NextPage

local function Announce()
    local kind = ({ suffix = "Suffix scan", vendor = "Vendor scan", full = "Full scan" })[pass.mode]
    ns.SetStatus(("Scanning: %d items"):format(pass.items), ("%s, pass %d"):format(kind, pass.number))
end

local function FinishPass()
    if pass.mode ~= "vendor" then
        local qualities = { [2] = true, [3] = pass.mode == "full" or ns.set.includeRare or nil }
        ns.Market.CloseSuffixScan(pass.started, qualities)
        ns.Market.LearnMultipliers()
    end
    C.stats[pass.mode] = { items = pass.items, t = ns.Now(), took = GetTime() - pass.clock }
    C.RefreshDeals()
    ns.Fire("VENDOR")
    ns.Fire("PASS_DONE", pass.mode)
    if pass.mode == "full" then
        ns.SetStatus("Full scan done", ("%d items in %s"):format(pass.items, M.Ago(math.floor(GetTime() - pass.clock))))
        pass = nil
        PlanGaps()
        ns.Fire("SCAN_STATE")
        return
    end
    ns.SetStatus(("Pass %d done: %d items"):format(pass.number, pass.items))
    local mode, number = pass.mode, pass.number
    pass.waiting = true
    local token = pass
    -- A short rest keeps the budget for learning sales and for the player's own checks.
    C_Timer.After(ns.set.learnSales and mode == "suffix" and 20 or 5, function()
        if pass == token then
            StartPass(mode, number + 1)
        end
    end)
end

local function Failed(ok)
    if not pass then
        return true
    end
    if not ok then
        pass.failures = (pass.failures or 0) + 1
        if pass.failures > 3 then
            C.Stop("The auction house stopped answering. Press Start Scan to try again.")
        else
            StartPass(pass.mode, pass.number, pass.failures)
        end
        return true
    end
end

local function PageDone(ok)
    if Failed(ok) then
        return
    end
    if pass.resync then
        -- Blizzard's Buy tab shares these results and fetched a page of its own.
        pass.resync = nil
        local rows = C_AuctionHouse.GetBrowseResults()
        ProcessRows(rows, pass.count + 1)
        pass.count = #rows
    end
    Announce()
    UpdateTouched()
    ns.Fire("VENDOR")
    local pastCap = pass.mode == "vendor" and (pass.maxPrice or 0) > C.VendorCap()
    if pastCap or C_AuctionHouse.HasFullBrowseResults() then
        FinishPass()
    else
        NextPage()
    end
end

--------------------------------------------------------------------------------------------------
-- After a full scan, reads the price ladder of the commodities most worth a look.

C.gaps = {}
C.GAP_ITEMS = 50
local gapQueue = {}

function PlanGaps()
    gapQueue = {}
    local spendable = M.Spendable(GetMoney(), ns.set.reservePct)
    local list = {}
    for key, entry in pairs(ns.market.price) do
        local itemID, suffixName = S.ParseKey(key)
        if not suffixName and entry.p and entry.q >= 10 and entry.t >= ns.Now() - 1800 and entry.p * 5 <= spendable then
            -- An item still loading may turn out to be no commodity; its search then just fails.
            if ns.Items.IsCommodity(C_AuctionHouse.MakeItemKey(itemID, 0, 0, 0)) ~= false then
                list[#list + 1] = { itemID, entry.q * math.min(entry.p, 100) }
            end
        end
    end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    for index = 1, math.min(C.GAP_ITEMS, #list) do
        gapQueue[index] = list[index][1]
    end
end

local function ReadGap(itemID, tiers)
    -- One listing at 999g is no market, and a pile that takes a week to sell is no quick flip.
    local flow = ns.Dip.Flow(itemID)
    local gap = M.BestGap(tiers, C.BuyCap(), 5, ns.Dip.Reference(itemID, tiers) or 0, flow and math.max(20, flow * 24))
    C.gaps[itemID] = gap
    if gap then
        gap.itemID, gap.seen = itemID, ns.Now()
    end
end

-- Gaps that pay the profit set on Dip Watch, best first, and the nearest miss.
function C.Gaps()
    local good, nearest = {}, nil
    for _, gap in pairs(C.gaps) do
        if ns.Now() - gap.seen < 1800 then
            if gap.pct >= math.max(1, ns.set.dipMargin) then
                good[#good + 1] = gap
            elseif not nearest or gap.pct > nearest.pct then
                nearest = gap
            end
        end
    end
    table.sort(good, function(a, b)
        if a.profit ~= b.profit then
            return a.profit > b.profit
        end
        return a.itemID < b.itemID
    end)
    return good, nearest, #gapQueue
end

ns.Listen("LOADED", function()
    C_Timer.NewTicker(0.5, function()
        if #gapQueue > 0 and not pass and not ns.Queue.Has("gap") and ns.Queue.Budget() > 20 then
            local itemID = table.remove(gapQueue, 1)
            ns.Buy.SearchCommodity(itemID, "gap", false, function(ok, tiers)
                if ok then
                    ReadGap(itemID, tiers)
                    ns.SetStatus(#gapQueue > 0 and ("Reading price ladders, %d left"):format(#gapQueue) or "Full scan done", nil)
                    ns.Fire("VENDOR")
                end
            end)
        end
    end)
end)
ns.Listen("AH_CLOSED", function() gapQueue = {} end)

local function BrowseFailure()
    return "failed"
end

function NextPage()
    local token = pass
    ns.Queue.Push({
        group = "browse",
        name = "next page",
        retries = 2,
        send = C_AuctionHouse.RequestMoreBrowseResults,
        events = {
            AUCTION_HOUSE_BROWSE_RESULTS_ADDED = function(added)
                if pass ~= token then
                    return true
                end
                if not pass.resync then
                    ProcessRows(added)
                    pass.count = pass.count + #added
                end
                return true
            end,
            AUCTION_HOUSE_BROWSE_RESULTS_UPDATED = function()
                if pass ~= token then
                    return true
                end
                local rows = C_AuctionHouse.GetBrowseResults()
                ProcessRows(rows, pass.count + 1)
                pass.count = #rows
                return true
            end,
            AUCTION_HOUSE_BROWSE_FAILURE = BrowseFailure,
        },
        done = function(ok)
            if pass == token then
                PageDone(ok)
            end
        end,
    })
end

function StartPass(mode, number, failures)
    ns.Queue.Clear("browse")
    unresolved, touched = {}, {}
    ns.Market.NewScan()
    pass = { mode = mode, number = number, items = 0, count = 0, started = ns.Now(), clock = GetTime(), failures = failures }
    local token = pass
    Announce()
    ns.Queue.Push({
        group = "browse",
        name = mode .. " scan",
        retries = 2,
        send = function()
            C_AuctionHouse.SendBrowseQuery(BuildQuery(mode))
        end,
        events = {
            AUCTION_HOUSE_BROWSE_RESULTS_UPDATED = function()
                if pass ~= token then
                    return true
                end
                local rows = C_AuctionHouse.GetBrowseResults()
                ProcessRows(rows)
                pass.count = #rows
                return true
            end,
            AUCTION_HOUSE_BROWSE_FAILURE = BrowseFailure,
        },
        done = function(ok)
            if pass == token then
                PageDone(ok)
            end
        end,
    })
    ns.Fire("SCAN_STATE")
end

function C.Start(mode)
    if mode == "vendor" then
        C.vendorDeals = {}
    end
    StartPass(mode, 1)
end

function C.Stop(reason)
    pass = nil
    ns.Queue.Clear("browse")
    ns.SetStatus(reason or "Stopped", "")
    ns.Fire("SCAN_STATE")
end

-- Blizzard's Buy tab shares the browse results, so a search there invalidates our paging.
ns.Listen("FOREIGN_SEARCH", function(name)
    if pass and not pass.waiting and (name == "SendBrowseQuery" or name:find("^SearchFor")) then
        StartPass(pass.mode, pass.number, pass.failures)
    elseif pass and name == "RequestMoreBrowseResults" then
        pass.resync = true
    end
end)

ns.Listen("AH_CLOSED", function()
    if pass then
        C.Stop("Closed")
    end
end)

function C.SortedDeals(source, field)
    local list = {}
    local oldest = ns.Now() - 1800
    for _, deal in pairs(source) do
        if deal.seen >= oldest then
            list[#list + 1] = deal
        end
    end
    table.sort(list, function(a, b)
        if a[field] ~= b[field] then
            return a[field] > b[field]
        end
        return a.itemID < b.itemID
    end)
    return list
end
