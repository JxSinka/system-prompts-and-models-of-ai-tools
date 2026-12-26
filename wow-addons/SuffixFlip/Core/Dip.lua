-- Dip Watch: keeps an eye on up to three commodities and works out how many to buy.
local _, ns = ...

local D = { data = {}, history = {} }
ns.Dip = D

local M = ns.Math

D.SLOTS = 3
D.EVERY = 5 -- seconds between stock checks

local running, turn, nextAt, looks = false, 0, 0, 0

function D.Slot(index)
    return ns.set.slots[tostring(index)]
end

-- how = { pct = share to buy instead of the usual third, craft = true when it won't be resold }
function D.SetSlot(index, itemID, maxPrice, how)
    ns.set.slots[tostring(index)] = itemID and { itemID = itemID, max = maxPrice or 0, need = 0, pct = how and how.pct,
        craft = how and how.craft } or false
    if itemID then
        ns.Items.Get(itemID)
    end
    ns.Fire("DIP")
end

function D.Running()
    return running
end

-- How fast stock disappears, in units an hour. Our own purchases don't count.
-- Cancelled listings do, so this runs a little high.
function D.LearnFlow(itemID, before, after, seconds, bought)
    if seconds <= 0 or seconds > 900 then
        return
    end
    local left, stock = {}, 0
    for _, tier in ipairs(after) do
        left[tier.price] = tier.qty
    end
    for _, tier in ipairs(before) do
        stock = stock + tier.qty
    end
    -- Buyers empty the cheapest pile before touching the next. Dearer stock that goes first was pulled.
    local gone = 0
    for _, tier in ipairs(before) do
        local remains = left[tier.price] or 0
        gone = gone + math.max(0, tier.qty - remains)
        if remains > 0 then
            break
        end
    end
    gone = math.min(math.max(0, gone - (bought or 0)), math.max(50, stock * 0.2))
    local flow = ns.market.flow[itemID] or { u = 0, s = 0 }
    flow.u = flow.u + gone
    flow.s = flow.s + seconds
    -- Fade old evidence once there are six hours of it.
    if flow.s > 21600 then
        flow.u, flow.s = flow.u / 2, flow.s / 2
    end
    ns.market.flow[itemID] = flow
end

-- Units sold per hour, or nil before ten minutes of watching.
function D.Flow(itemID)
    local flow = ns.market.flow[itemID]
    if flow and flow.s >= 600 then
        return flow.u / flow.s * 3600
    end
end

-- The most a unit can be counted on to bring: the usual price, or the middle unit of the stock before
-- we touch it. Buying a pile leaves only dearer listings, and those are no market of their own.
function D.Reference(itemID, tiers)
    return ns.Market.Usual(itemID) or M.MiddleUnit(tiers)
end

-- The price to ask so the stack sells within `hours`. `reference` is set when planning a purchase and
-- caps the answer. Returns price, units ahead, how it was found.
function D.ResalePrice(itemID, tiers, hours, reference)
    if not tiers or #tiers == 0 then
        return nil
    end
    tiers = M.WithoutBait(tiers)
    -- A listing we already hold may ask for more, up to twice the usual price.
    local usual = ns.Market.Usual(itemID)
    local cap = reference or usual and usual * 2 or tiers[1].price * 3
    local flow = D.Flow(itemID)
    if flow then
        local price, ahead = M.PriceWithAhead(tiers, flow * hours)
        return math.min(price, cap), ahead, "flow"
    end
    if hours <= 1 then
        return math.min(tiers[1].price, cap), 0, "lowest"
    end
    local stock = 0
    for _, tier in ipairs(tiers) do
        stock = stock + (tier.price <= cap and tier.qty or 0)
    end
    local price, ahead = M.PriceWithAhead(tiers, stock * 0.25)
    return math.min(price, cap), ahead, "stock"
end

function D.Received(itemID, tiers, own)
    local now = GetTime()
    local data = D.data[itemID] or { bought = 0 }
    if data.tiers then
        D.LearnFlow(itemID, data.tiers, tiers, now - data.t, data.bought)
    end
    data.tiers, data.t, data.own, data.bought, data.stale = tiers, now, own, 0, nil
    data.low = tiers[1] and tiers[1].price
    D.data[itemID] = data
    if data.low then
        local units = 0
        for _, tier in ipairs(tiers) do
            units = units + tier.qty
        end
        ns.Market.SeenCommodity(itemID, data.low, units)
        local list = D.history[itemID] or {}
        D.history[itemID] = list
        local last = list[#list]
        if not last or last[2] ~= data.low then
            list[#list + 1] = { ns.Now(), data.low, units }
            if #list > 60 then
                table.remove(list, 1)
            end
        end
    end
    -- A slot without a price gets one from the first look at the stock.
    for index = 1, D.SLOTS do
        local slot = D.Slot(index)
        if slot and slot.itemID == itemID and slot.max == 0 then
            local usual = ns.Market.Usual(itemID)
            local resale = D.ResalePrice(itemID, tiers, 24, D.Reference(itemID, tiers))
            slot.max = usual and M.MaxBuy(usual, ns.set.dipMargin) or resale and M.MaxBuy(resale, ns.set.dipMargin) or 0
        end
    end
    ns.Fire("DIP")
end

-- Everything the panel shows about one slot.
function D.Plan(index)
    local slot = D.Slot(index)
    if not slot then
        return nil
    end
    local itemID = slot.itemID
    local data = D.data[itemID]
    local plan = { slot = slot, itemID = itemID, name = ns.Items.DisplayName(itemID), data = data }
    plan.usual, plan.usualFrom = ns.Market.Usual(itemID)
    if not data or not data.tiers or #data.tiers == 0 then
        plan.state = data and "none listed" or "waiting"
        return plan
    end
    plan.self = (slot.need or 0) > 0 or slot.craft
    -- One item may tie up as much as one gear buy, counting what we already hold of it.
    local budget, held = M.Spendable(GetMoney(), ns.set.reservePct), 0
    if not plan.self then
        held = ns.Ledger.HeldCost(ns.Suffix.Key(itemID, ""))
        local cap = math.max(0, ns.Scan.BuyCap(held) - held)
        plan.capped = cap < budget
        budget = math.min(budget, cap)
    end
    plan.held = held
    local pct = slot.done and 0 or slot.pct or ns.set.dipBuyPct
    plan.buy = M.PlanBuy(data.tiers, slot.max, pct, budget)
    if (slot.need or 0) > 0 and plan.buy.eligible > 0 then
        -- Buying for yourself: a fixed count instead of a share of the stock.
        local want = math.min(slot.need, plan.buy.eligible)
        plan.buy = M.PlanBuy(data.tiers, slot.max, want / plan.buy.eligible * 100, budget)
    end
    plan.wall = M.Wall(data.tiers, slot.max, math.max(1, plan.buy.want))
    -- What the rest of the stock would let us ask once our batch is bought.
    local rest, left = {}, plan.buy.qty
    for _, tier in ipairs(data.tiers) do
        local take = math.min(left, tier.qty)
        left = left - take
        if tier.qty > take then
            rest[#rest + 1] = { price = tier.price, qty = tier.qty - take }
        end
    end
    plan.resale, plan.ahead, plan.how = D.ResalePrice(itemID, #rest > 0 and rest or data.tiers, 24, D.Reference(itemID, data.tiers))
    plan.payUpTo = plan.resale and M.MaxBuy(plan.resale, ns.set.dipMargin)
    plan.flow = D.Flow(itemID)
    if plan.buy.qty > 0 and plan.resale then
        plan.average = plan.buy.total / plan.buy.qty
        plan.profit = M.Net(plan.resale * plan.buy.qty) - plan.buy.total
        plan.pays = plan.average <= plan.payUpTo
    end
    plan.state = slot.done and "done" or slot.max == 0 and "set a max" or data.low <= slot.max and "IN RANGE" or "above max"
    return plan
end

-- `anyway` buys although the profit check fails.
function D.Buy(index, anyway)
    local plan = D.Plan(index)
    if not plan or not plan.buy or plan.buy.qty <= 0 then
        return false, plan and plan.capped and plan.buy.want > 0 and "you hold as much of this as your limit allows" or "nothing to buy"
    end
    if plan.data.stale or GetTime() - plan.data.t > 60 then
        return false, "that stock check is old, wait for the next one"
    end
    if not plan.self and not plan.pays and not anyway then
        return false, "the profit check fails", true
    end
    return ns.Buy.StartCommodity({
        itemID = plan.itemID, qty = plan.buy.qty, total = plan.buy.total, src = plan.self and "self" or "dip",
        sell = not plan.self and plan.resale or nil,
    })
end

ns.Listen("COMMODITY_DONE", function(ok, order)
    local data = D.data[order.itemID]
    if ok and data then
        data.bought = data.bought + order.qty
        data.stale = true
    end
    for index = 1, D.SLOTS do
        local slot = D.Slot(index)
        if slot and slot.itemID == order.itemID then
            if ok and order.src == "self" and (slot.need or 0) > 0 then
                slot.need = math.max(0, slot.need - order.qty)
                slot.done = slot.need == 0 or nil
            end
            turn = index - 1 -- look at this one again first
        end
    end
    nextAt = 0
end)

local function Tick()
    if not running or GetTime() < nextAt or ns.Queue.Has("dip") or ns.Buy.commodity then
        return
    end
    -- Stay on a slot whose price is in range, and give the others every third look.
    local stay = D.Slot(turn) and D.data[D.Slot(turn).itemID]
    if stay and stay.low and stay.low <= D.Slot(turn).max and looks < 2 then
        turn, looks = turn - 1, looks + 1
    else
        looks = 0
    end
    for _ = 1, D.SLOTS do
        turn = turn % D.SLOTS + 1
        local slot = D.Slot(turn)
        if slot then
            local itemID = slot.itemID
            nextAt = GetTime() + D.EVERY
            ns.Buy.SearchCommodity(itemID, "dip", false, function(ok, tiers, own)
                if ok then
                    D.Received(itemID, tiers, own)
                    ns.SetStatus(nil, "Watching " .. D.Count() .. " item" .. (D.Count() == 1 and "" or "s"))
                else
                    ns.SetStatus(ns.Items.DisplayName(itemID) .. " isn't sold as a commodity or didn't answer")
                end
            end)
            return
        end
    end
end

function D.Count()
    local count = 0
    for index = 1, D.SLOTS do
        if D.Slot(index) then
            count = count + 1
        end
    end
    return count
end

function D.Start()
    running, nextAt = true, 0
    ns.SetStatus("Watching", D.Count() .. " slots")
    ns.Fire("SCAN_STATE")
end

function D.Stop()
    running = false
    ns.Queue.Clear("dip")
    ns.Fire("SCAN_STATE")
end

ns.Listen("AH_CLOSED", D.Stop)
ns.Listen("LOADED", function()
    C_Timer.NewTicker(0.5, Tick)
end)

--------------------------------------------------------------------------------------------------
-- The bag craft from the video: linen into bags a vendor buys.

D.crafts = {
    { itemID = 4238, name = "Linen Bag", mat = 2589, matName = "Linen Cloth", count = 6, extra = 3, extraName = "Coarse Thread" },
}

function D.Craft(craft)
    local item = ns.Items.Get(craft.itemID)
    local vendor = item and item.v or 200
    local other = craft.extra * ns.set.threadCost
    local breakeven = M.CraftBreakeven(vendor, other, craft.count)
    local now = ns.Market.Lowest(craft.mat)
    return { vendor = vendor, other = other, breakeven = breakeven, now = now,
        profit = now and vendor - other - craft.count * now }
end
