-- Pure arithmetic. Nothing in this file calls the game, so tests/ can check every rule.
local _, ns = ...

local M = {}
ns.Math = M

M.AH_CUT = 0.05

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

function M.Round(value)
    return floor(value + 0.5)
end

function M.Median(values)
    local n = #values
    if n == 0 then
        return nil
    end
    local sorted = {}
    for i = 1, n do
        sorted[i] = values[i]
    end
    table.sort(sorted)
    if n % 2 == 1 then
        return sorted[(n + 1) / 2]
    end
    return (sorted[n / 2] + sorted[n / 2 + 1]) / 2
end

-- The value a share `q` of the list stays at or under.
function M.Percentile(values, q)
    if #values == 0 then
        return nil
    end
    local sorted = {}
    for i = 1, #values do
        sorted[i] = values[i]
    end
    table.sort(sorted)
    return sorted[max(1, ceil(#sorted * q - 1e-9))]
end

-- The price of the middle unit on a ladder. A few units at 4g don't move it.
function M.MiddleUnit(tiers)
    local stock, before = 0, 0
    for _, tier in ipairs(tiers) do
        stock = stock + tier.qty
    end
    for _, tier in ipairs(tiers) do
        before = before + tier.qty
        if before * 2 >= stock then
            return tier.price
        end
    end
end

-- What the mail brings after the auction house takes its share.
function M.Net(sell)
    return sell - floor(sell * M.AH_CUT + 1e-6)
end

function M.Profit(buy, sell)
    return M.Net(sell) - buy
end

function M.ProfitPct(buy, sell)
    if buy <= 0 then
        return 0
    end
    return M.Profit(buy, sell) / buy * 100
end

-- Lowest listing price that still returns the cost plus pct percent.
function M.FloorPrice(cost, pct)
    local target = cost * (1 + pct / 100)
    local price = ceil(target / (1 - M.AH_CUT))
    while price > 1 and M.Net(price - 1) >= target do
        price = price - 1
    end
    while M.Net(price) < target do
        price = price + 1
    end
    return price
end

function M.Spendable(purse, reservePct)
    return max(0, floor(purse * (1 - reservePct / 100)))
end

function M.Batch(eligible, pct)
    if eligible <= 0 or pct <= 0 then
        return 0
    end
    return min(eligible, ceil(eligible * pct / 100 - 1e-9))
end

-- The most to pay for something that resells at `sell` and should return marginPct percent.
function M.MaxBuy(sell, marginPct)
    return floor(sell * (1 - M.AH_CUT) / (1 + marginPct / 100) + 1e-6)
end

-- tiers: { {price, qty}, ... } cheapest first. Decides how many units to buy.
function M.PlanBuy(tiers, maxPrice, pct, budget)
    local plan = { eligible = 0, eligibleCost = 0, want = 0, qty = 0, total = 0, top = 0 }
    for _, tier in ipairs(tiers) do
        if tier.price <= maxPrice then
            plan.eligible = plan.eligible + tier.qty
            plan.eligibleCost = plan.eligibleCost + tier.qty * tier.price
        end
    end
    plan.want = M.Batch(plan.eligible, pct)
    local left = plan.want
    for _, tier in ipairs(tiers) do
        if left <= 0 or tier.price > maxPrice then
            break
        end
        local affordable = floor((budget - plan.total) / tier.price)
        local take = min(left, tier.qty, max(0, affordable))
        if take > 0 then
            plan.qty = plan.qty + take
            plan.total = plan.total + take * tier.price
            plan.top = tier.price
            left = left - take
        end
        if take < tier.qty then
            plan.nextPrice = tier.price
            break
        end
    end
    plan.limited = plan.qty < plan.want
    return plan
end

-- Looks for a gap in the price ladder: cheap units with a much dearer pile behind them. Buying
-- everything up to the gap and relisting 1c under the next pile needs no price history.
-- Returns { units, cost, max, next, sell, profit, pct } for the best gap `budget` can take. `cap` is
-- the most to count on for one unit, `maxUnits` the most that would sell in good time.
function M.BestGap(tiers, budget, minUnits, cap, maxUnits)
    local units, cost, best = 0, 0, nil
    for index = 1, #tiers - 1 do
        local tier = tiers[index]
        units = units + tier.qty
        cost = cost + tier.qty * tier.price
        if cost > budget or maxUnits and units > maxUnits then
            break
        end
        local sell = min(tiers[index + 1].price - 1, cap)
        if units >= minUnits and sell > tier.price then
            local profit = M.Net(sell * units) - cost
            if not best or profit > best.profit then
                best = { units = units, cost = cost, max = tier.price, next = tiers[index + 1].price,
                    sell = sell, profit = profit, pct = profit / cost * 100 }
            end
        end
    end
    return best
end

-- The wall is the first price above maxPrice holding at least `size` units: listing behind it
-- means waiting for all of it to sell. Falls back to the largest pile above maxPrice.
function M.Wall(tiers, maxPrice, size)
    local units, cost, biggest = 0, 0, nil
    local result
    for _, tier in ipairs(tiers) do
        if tier.price > maxPrice then
            if tier.qty >= size then
                result = { price = tier.price, qty = tier.qty, units = units, cost = cost }
                break
            end
            if not biggest or tier.qty > biggest.qty then
                biggest = { price = tier.price, qty = tier.qty, units = units, cost = cost }
            end
            units = units + tier.qty
            cost = cost + tier.qty * tier.price
        end
    end
    return result or biggest
end

-- Leaves out a few cheap units at the front: one unit at 20c under 3,000 at 60c is bait, not a price.
function M.WithoutBait(tiers)
    local stock, before = 0, 0
    for _, tier in ipairs(tiers) do
        stock = stock + tier.qty
    end
    local enough = max(5, stock * 0.02)
    for index, tier in ipairs(tiers) do
        before = before + tier.qty
        if before >= enough then
            local rest = {}
            for at = index, #tiers do
                rest[#rest + 1] = tiers[at]
            end
            return rest
        end
    end
    return tiers
end

-- Highest price that still has no more than `units` units listed cheaper than it.
-- Posting there puts you 1c under the pile that would have been one too many.
function M.PriceWithAhead(tiers, units)
    local ahead = 0
    for index, tier in ipairs(tiers) do
        if ahead + tier.qty > units then
            if index == 1 then
                return tier.price, 0
            end
            return max(tier.price - 1, tiers[index - 1].price), ahead
        end
        ahead = ahead + tier.qty
    end
    local last = tiers[#tiers]
    return last and last.price, ahead
end

-- Most the materials can cost each before vendoring the finished item loses money.
function M.CraftBreakeven(vendorPrice, otherCost, count)
    return floor((vendorPrice - otherCost) / count)
end

-- Suffix value as a multiple of the item's typical price. `samples` items taught us `learned`;
-- the seed counts as `weight` items. Averaging logs keeps 2x and 0.5x symmetrical.
function M.BlendMultiplier(seed, learned, samples, weight)
    if not learned or samples <= 0 then
        return seed
    end
    if not seed then
        return learned
    end
    return math.exp((samples * math.log(learned) + weight * math.log(seed)) / (samples + weight))
end

-- 12345 -> "1g 23s 45c". `units` keeps only the largest coins.
function M.Plain(copper, units)
    if not copper then
        return "?"
    end
    local sign = copper < 0 and "-" or ""
    copper = M.Round(math.abs(copper))
    local gold, silver, rest = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    local parts = {}
    if gold > 0 then
        table.insert(parts, gold .. "g")
    end
    if silver > 0 then
        table.insert(parts, silver .. "s")
    end
    if rest > 0 or #parts == 0 then
        table.insert(parts, rest .. "c")
    end
    while units and #parts > units do
        table.remove(parts)
    end
    return sign .. table.concat(parts, " ")
end

local GOLD, SILVER, COPPER = "|cffffd700g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"

-- Colored coin text. `units` keeps only the largest coins, for narrow columns.
function M.Coins(copper, units, plus)
    if not copper then
        return "?"
    end
    local sign = copper < 0 and "-" or (plus and copper > 0 and "+" or "")
    copper = M.Round(math.abs(copper))
    local gold, silver, rest = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    local parts = {}
    if gold > 0 then
        table.insert(parts, gold .. GOLD)
    end
    if silver > 0 then
        table.insert(parts, silver .. SILVER)
    end
    if rest > 0 or #parts == 0 then
        table.insert(parts, rest .. COPPER)
    end
    while units and #parts > units do
        table.remove(parts)
    end
    return sign .. table.concat(parts, " ")
end

function M.Ago(seconds)
    if seconds < 60 then
        return ("%ds"):format(seconds)
    elseif seconds < 3600 then
        return ("%dm"):format(floor(seconds / 60))
    elseif seconds < 86400 then
        return ("%dh"):format(floor(seconds / 3600))
    end
    return ("%dd"):format(floor(seconds / 86400))
end
