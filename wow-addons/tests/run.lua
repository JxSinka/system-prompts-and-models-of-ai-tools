-- lua5.1 tests/run.lua   (from the wow-addons folder)
package.path = "tests/?.lua;" .. package.path
local Mock, World = require("mock"), require("world")

local passed, failed = 0, {}
local function Test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
        passed = passed + 1
    else
        failed[#failed + 1] = name .. "\n    " .. tostring(err)
    end
end
local function Eq(got, want, what)
    if got ~= want then
        error(("%s: got %s, want %s"):format(what or "value", tostring(got), tostring(want)), 2)
    end
end
local function Near(got, want, slack, what)
    if not got or math.abs(got - want) > slack then
        error(("%s: got %s, want about %s"):format(what or "value", tostring(got), tostring(want)), 2)
    end
end

local function Copy(source)
    local out = {}
    for key, value in pairs(source) do
        out[key] = type(value) == "table" and Copy(value) or value
    end
    return out
end

local function Client(options, saved)
    options = options or {}
    options.items, options.suffixes = Copy(World.items), World.suffixes
    options.classicLinks = os.getenv("CLASSIC_LINKS") == "1"
    local client = Mock.Install(options)
    local ns = client:LoadAddon("SuffixFlip", saved)
    return client, ns
end

local function Open(client, ns, mode)
    client:OpenAH()
    ns.UI.Open()
    if mode then
        ns.UI.Select(mode)
    end
    client:Advance(0.5)
end

local function Status(client, ns)
    return client.Plain(ns.status[1])
end

----------------------------------------------------------------------------------------------------
-- Arithmetic, against numbers visible in the video

local _, pure = Client()
local M, S = pure.Math, pure.Suffix

Test("profit after the 5% cut matches the video", function()
    for _, case in ipairs({
        { 3700, 8200, 4090, 111 }, { 20000, 43000, 20850, 104 }, { 17090, 30000, 11410, 67 }, { 8000, 15000, 6250, 78 },
    }) do
        Eq(M.Profit(case[1], case[2]), case[3], "profit")
        Eq(M.Round(M.ProfitPct(case[1], case[2])), case[4], "percent")
    end
end)

Test("batch is a third, rounded up", function()
    for eligible, batch in pairs({ [6] = 2, [13] = 5, [5] = 2, [7] = 3, [4] = 2, [2] = 1, [40] = 14, [152] = 51, [1776] = 587, [1] = 1, [0] = 0 }) do
        Eq(M.Batch(eligible, 33), batch, "batch of " .. eligible)
    end
    Eq(M.Batch(100, 100), 100)
end)

Test("linen bag breaks even at 28c", function()
    Eq(M.CraftBreakeven(200, 30, 6), 28)
end)

Test("dip ceiling: 23c resale allows 18c", function()
    Eq(M.MaxBuy(23, 20), 18)
end)

Test("floor price is the lowest that still pays", function()
    for cost = 1, 3000, 7 do
        for _, pct in ipairs({ 0, 20, 60, 111 }) do
            local price = M.FloorPrice(cost, pct)
            assert(M.Net(price) >= cost * (1 + pct / 100) - 1e-6, "pays")
            assert(price == 1 or M.Net(price - 1) < cost * (1 + pct / 100), "is the lowest")
        end
    end
end)

Test("a small purse limits the batch, cheapest first", function()
    local plan = M.PlanBuy({ { price = 18, qty = 100 }, { price = 20, qty = 200 }, { price = 47, qty = 1476 }, { price = 50, qty = 9 } }, 47, 33, 3220)
    Eq(plan.eligible, 1776)
    Eq(plan.want, 587)
    Eq(plan.qty, 171)
    Eq(plan.total, 100 * 18 + 71 * 20)
    Eq(plan.top, 20)
    Eq(plan.limited, true)
    assert(plan.total <= 3220)
end)

Test("price with units ahead", function()
    local tiers = { { price = 22, qty = 64 }, { price = 30, qty = 500 }, { price = 50, qty = 5000 } }
    Eq((M.PriceWithAhead(tiers, 10)), 22)
    Eq((M.PriceWithAhead(tiers, 64)), 29)
    local price, ahead = M.PriceWithAhead(tiers, 600)
    Eq(price, 49)
    Eq(ahead, 564)
    Eq((M.PriceWithAhead(tiers, 1e9)), 50)
end)

Test("money text", function()
    Eq(M.Plain(0), "0c")
    Eq(M.Plain(1002), "10s 2c")
    Eq(M.Plain(-10000), "-1g")
    Eq(M.Plain(10032653), "1003g 26s 53c")
end)

----------------------------------------------------------------------------------------------------
-- Names

Test("suffix names split off, with and without the base name", function()
    Eq(S.Split("Lunar Wand of Fiery Wrath", "Lunar Wand"), "of Fiery Wrath")
    Eq(S.Split("Robe of the Magi of the Owl", "Robe of the Magi"), "of the Owl")
    Eq(S.Split("Robe of the Magi of the Owl"), "of the Owl")
    Eq(S.Split("Robe of the Magi"), nil)
    Eq(S.Split("Robe of the Magi", "Robe of the Magi"), nil)
end)

Test("item links give the random property ID", function()
    local id, suffix = S.IDFromLink("|cff1eff00|Hitem:12967::::::605:0:20:::::::::|h[War Knife of the Monkey]|h|r")
    Eq(id, 12967)
    Eq(suffix, 605)
    id, suffix = S.IDFromLink("item:2835")
    Eq(id, 2835)
    Eq(suffix, 0)
    Eq(S.IDFromLink(nil), nil)
end)

Test("groups: cloaks and weapons are not cloth", function()
    Eq(S.Group(4, 1, "INVTYPE_CHEST"), "Cloth")
    Eq(S.Group(4, 1, "INVTYPE_CLOAK"), "Cloak")
    Eq(S.Group(4, 0, "INVTYPE_FINGER"), "Jewelry")
    Eq(S.Group(2, 19), "Weapon")
    Eq(S.Group(7, 0), nil)
end)

Test("learned multipliers take over from the video's table", function()
    Near(S.Multiplier({}, "Cloth", "of Shadow Wrath"), 10.5, 0.001)
    Near(S.Multiplier({}, "Weapon", "of Shadow Wrath"), 4.6, 0.001)
    Eq(S.Multiplier({}, "Weapon", "of the Owl"), nil)
    local mult = { ["Cloth|of Shadow Wrath"] = { m = 4, n = 200 }, ["Weapon|of the Owl"] = { m = 2, n = 4 }, ["Weapon|of Magic"] = { m = 3, n = 5 } }
    Near(S.Multiplier(mult, "Cloth", "of Shadow Wrath"), 4.15, 0.1)
    Eq(S.Multiplier(mult, "Weapon", "of the Owl"), nil, "too few items")
    Eq(S.Multiplier(mult, "Weapon", "of Magic"), 3)
end)

----------------------------------------------------------------------------------------------------
-- Scanning

Test("a suffix scan pages through everything and learns multipliers", function()
    local client, ns = Client({ page = 20 })
    World.Fill(client)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(15)
    Eq(ns.Scan.stats.suffix.items, 76, "items")
    assert(client.calls.RequestMoreBrowseResults >= 3, "paged")
    Eq(client.dropped, nil, "no dropped messages")
    Eq(ns.db.suffixNames[5], "of Shadow Wrath")
    Near(ns.market.mult["Cloth|of Shadow Wrath"].m, 9, 1.5)
    Eq(#ns.Scan.deals, 0, "nothing is underpriced")
end)

Test("an underpriced name shows up as an estimate, never as ready", function()
    local client, ns = Client()
    World.Fill(client)
    for _, auction in ipairs(client.auctions) do
        if auction.itemID == 20003 and auction.suffix == 5 then
            auction.buyout = 5000
        end
    end
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(15)
    local deal = ns.Scan.deals[1]
    Eq(deal.key, "20003|of Shadow Wrath")
    Eq(deal.value.src, "est")
    Eq(deal.pass, false)
    -- The estimate: median of the five other names, times the multiplier, less 20%.
    Near(deal.sell, 5300 * deal.value.mult * 0.8, 2)
end)

local function WithSales(client, ns)
    for _ = 1, 4 do
        ns.Market.AddSale("15210|of Shadow Wrath", 366432)
    end
    return client:Auction(15210, 5, 65099)
end

Test("the Lunar Wand flip: check, then buy, one click each", function()
    local client, ns = Client()
    World.Fill(client)
    client.money = 600000
    local wand = WithSales(client, ns)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    local deal = ns.Scan.deals[1]
    Eq(deal.key, "15210|of Shadow Wrath")
    Eq(deal.pass, true, "passes every rule")
    Eq(deal.profit, 283012, "28g30s profit, as in the video")
    local card = ns.UI.tabs.suffix.right.children[1]
    client:Click(client:Find("Check", card))
    client:Advance(1.5)
    Eq(ns.Buy.checked.auctionID, wand.id)
    Eq(client.calls.PlaceBid, nil, "checking never buys")
    client:Click(client:Find("Buy", card))
    client:Advance(1)
    Eq(client.calls.PlaceBid, 1)
    Eq(client.money, 600000 - 65099)
    Eq(ns.market.buys[1].key, "15210|of Shadow Wrath")
    Eq(ns.market.buys[1].price, 65099)
    Eq(ns.Ledger.Own(15210, "of Shadow Wrath"), 1)
    Eq(#ns.Scan.deals, 0, "the deal is gone from the list")
end)

Test("buying needs a real click", function()
    local client, ns = Client()
    World.Fill(client)
    WithSales(client, ns)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    ns.Buy.Check(ns.Scan.deals[1], "suffix")
    client:Advance(30)
    Eq(client.calls.PlaceBid, nil, "nothing buys by itself")
    ns.Buy.Check(ns.Scan.deals[1], "suffix")
    client:Advance(2)
    local ok, err = pcall(ns.Buy.Confirm)
    Eq(ok, false)
    assert(tostring(err):find("hardware event"), err)
end)

Test("a second cheap copy blocks the buy and stays blocked", function()
    local client, ns = Client()
    World.Fill(client)
    WithSales(client, ns)
    client:Auction(15210, 5, 66000)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(6)
    local result
    ns.Buy.Check(ns.Scan.deals[1], "suffix", function(check) result = check end)
    client:Advance(1.5)
    Eq(result.ok, nil)
    assert(result.reason:find("another copy is listed at 6g 60s"), result.reason)
    Eq(ns.Buy.checked, nil)
    client:Advance(60)
    Eq(#ns.Scan.deals, 0, "later passes remember the other copy")
end)

Test("someone faster: the listing vanishes between check and buy", function()
    local client, ns = Client()
    World.Fill(client)
    local wand = WithSales(client, ns)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    local card = ns.UI.tabs.suffix.right.children[1]
    client:Click(client:Find("Check", card))
    client:Advance(1.5)
    client:Remove(wand)
    local before = client.money
    client:Click(client:Find("Buy", card))
    client:Advance(1)
    assert(Status(client, ns):find("Not bought: someone was faster"), Status(client, ns))
    Eq(client.money, before)
    Eq(#ns.market.buys, 0)
    Eq(#ns.Scan.deals, 0)
end)

Test("a price that rose is not bought at the new price", function()
    local client, ns = Client()
    World.Fill(client)
    local wand = WithSales(client, ns)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    wand.buyout = 300000
    local result
    ns.Buy.Check(ns.Scan.deals[1], "suffix", function(check) result = check end)
    client:Advance(1.5)
    Eq(result.ok, nil)
end)

Test("rules: gold share, copies owned, resale and price limits", function()
    local client, ns = Client()
    WithSales(client, ns)
    client.money = 100000
    local deal = ns.Scan.Appraise(15210, "of Shadow Wrath", 65099)
    client:Advance(1)
    deal = ns.Scan.Appraise(15210, "of Shadow Wrath", 65099)
    assert(deal.fails.gold, "65s of a 10g purse is over 25%")
    client.money = 10000000
    Eq(ns.Scan.Appraise(15210, "of Shadow Wrath", 65099).pass, true)
    ns.set.maxResale = 100000
    assert(ns.Scan.Appraise(15210, "of Shadow Wrath", 65099).fails.sell)
    ns.set.maxResale, ns.set.maxBuy = 0, 60000
    assert(ns.Scan.Appraise(15210, "of Shadow Wrath", 65099).fails.buy)
    ns.set.maxBuy = 0
    for _ = 1, 2 do
        ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
    end
    assert(ns.Scan.Appraise(15210, "of Shadow Wrath", 65099).fails.own)
end)

Test("two stat rolls of one name count as competing copies", function()
    local client, ns = Client()
    for _ = 1, 3 do
        ns.Market.AddSale("12967|of the Monkey", 20000)
    end
    client:Auction(12967, 605, 5000)
    client:Auction(12967, 606, 6000)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(6)
    Eq(ns.market.price["12967|of the Monkey"].p, 5000)
    Eq(ns.market.price["12967|of the Monkey"].p2, 6000)
    Eq(#ns.Scan.deals, 0, "capped at 59s99c, 14% is not worth showing")
end)

Test("wheel: off by default, and a trackpad swipe can't check and buy in one go", function()
    local client, ns = Client()
    World.Fill(client)
    client.money = 600000
    WithSales(client, ns)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    local wheel = ns.UI.tabs.suffix.OnWheel
    wheel()
    client:Advance(1)
    Eq(ns.Buy.checked, nil, "off does nothing")
    ns.set.wheel = true
    client.clicking = true
    for _ = 1, 20 do
        wheel()
        client:Advance(0.1)
    end
    Eq(client.calls.PlaceBid, nil, "one long swipe only checks")
    assert(ns.Buy.checked, "checked")
    client:Advance(1)
    wheel()
    client.clicking = false
    client:Advance(1)
    Eq(client.calls.PlaceBid, 1)
end)

Test("the scan recovers when the server drops or ignores messages", function()
    local client, ns = Client()
    World.Fill(client)
    client.silent = true
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(12)
    client.silent = false
    client:Advance(25)
    assert(ns.Scan.stats.suffix, "finished a pass")
end)

Test("a dead auction house stops the scan with a message", function()
    local client, ns = Client()
    client.silent = true
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(200)
    Eq(ns.Scan.Running(), nil)
    assert(Status(client, ns):find("stopped answering"), Status(client, ns))
end)

Test("searches stay under 90 a minute", function()
    local client, ns = Client()
    World.Fill(client)
    ns.set.minSales = 3
    for index = 1, 12 do
        for _, auction in ipairs(client.auctions) do
            if auction.itemID == 20000 + index and auction.suffix == 5 then
                auction.buyout = 6000
            end
        end
    end
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(400)
    local worst = 0
    for index, at in ipairs(client.messages) do
        local count = 0
        for later = index, #client.messages do
            if client.messages[later] - at < 60 then
                count = count + 1
            end
        end
        worst = math.max(worst, count)
    end
    assert(worst <= 90, "sent " .. worst .. " in a minute")
    assert(client.calls.SendSellSearchQuery >= 12, "learned in the background")
end)

Test("everything goes quiet when the player opens Blizzard's tabs", function()
    local client, ns = Client()
    World.Fill(client)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(3)
    client.G.AuctionHouseFrame:SetDisplayMode({ "BrowseResultsFrame" })
    Eq(ns.PanelShown(), false)
    client:Advance(1)
    local sent = #client.messages
    client:Advance(120)
    Eq(#client.messages, sent)
    ns.UI.Open()
    client:Advance(30)
    assert(#client.messages > sent, "resumes on return")
end)

----------------------------------------------------------------------------------------------------
-- Learning sales

Test("vanished auctions count as sales unless they expired or were relisted", function()
    local _, ns = Client()
    local now = 1000000
    local before = {
        [1] = { "of the Owl", 5000, now + 9000, "Ann" }, -- bought
        [2] = { "of the Owl", 5100, now - 10, "Bob" }, -- ran out
        [3] = { "of the Owl", 5200, now + 9000, "Cid" }, -- relisted
        [4] = { "of the Owl", 5300, now + 9000, "Dee" }, -- still there
        [5] = { "of the Owl", 5400, now + 9000, "Me", 1 }, -- ours
        [6] = { "of the Owl", 99999, now + 9000, "Eve" }, -- beyond an incomplete list
    }
    local after = { [4] = before[4], [7] = { "of the Owl", 4900, now + 80000, "Cid" } }
    local sold = ns.Learn.Vanished(before, after, false, 60000, now)
    Eq(#sold, 1)
    Eq(sold[1].price, 5000)
    Eq(#ns.Learn.Vanished(before, after, true, 60000, now), 1, "a dear copy doesn't sell while a cheaper one stands")
    Eq(#ns.Learn.Vanished(before, {}, true, 60000, now), 0, "an empty answer proves nothing")
    local pulled = { [1] = { "of the Owl", 9000, now + 9000, "Eve" }, [2] = { "of the Owl", 9001, now + 9000, "Eve" }, [3] = { "of the Bear", 5, now + 9000, "Al" } }
    Eq(#ns.Learn.Vanished(pulled, { [3] = pulled[3] }, true, 60000, now), 1, "one seller, one sale at most")
end)

local function Sellers(client)
    World.Fill(client)
    client.money = 10000000
    local cheap
    for _, auction in ipairs(client.auctions) do
        if auction.itemID == 20003 and auction.suffix == 5 then
            cheap = auction
        end
    end
    cheap.buyout = 5000
    local others = {}
    for index = 1, 3 do
        others[index] = client:Auction(20003, 5, 50000 + index)
    end
    return cheap, others
end

Test("sales learned while scanning turn an estimate into a ready deal", function()
    local client, ns = Client()
    local cheap, others = Sellers(client)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(60)
    assert(ns.market.snap[20003], "followed")
    client:Remove(cheap)
    for _, auction in ipairs(others) do
        client:Remove(auction)
    end
    client:Advance(1700)
    client:Auction(20003, 5, 5000)
    client:Advance(60)
    local prices = ns.Market.Sales(20003, "of Shadow Wrath")
    Eq(#prices, 4)
    local deal = ns.Scan.deals[1]
    Eq(deal.key, "20003|of Shadow Wrath")
    Eq(deal.value.src, "sold")
    Eq(deal.sell, 50002)
    Eq(deal.pass, true)
    ns.set.countVanished = false
    ns.Scan.RefreshDeals()
    Eq(ns.Scan.deals[1].value.src, "est", "unticking the option ignores them")
end)

Test("cancelled dear copies never become sales", function()
    local client, ns = Client()
    local _, others = Sellers(client)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(60)
    for _, auction in ipairs(others) do
        client:Remove(auction)
    end
    client:Advance(1700)
    Eq(#ns.Market.Sales(20003, "of Shadow Wrath"), 0, "the cheap copy was still there")
    Eq(ns.Market.Believable(20003, "of Shadow Wrath", 99990000), false, "999g is no price for this")
    Eq(ns.Market.Believable(20003, "of Shadow Wrath", 50000), true)
end)

----------------------------------------------------------------------------------------------------
-- Vendor flips

Test("vendor scan: finds, buys and sells back an item under vendor price", function()
    local client, ns = Client()
    client:Auction(2398, 0, 91)
    client:Auction(2398, 0, 95)
    client:Auction(7074, 0, 2, { count = 40 })
    client:Auction(7074, 0, 5, { count = 40 })
    Open(client, ns, "vendor")
    client:Click(client:Find("Start Scan"))
    client:Advance(4)
    local deals = ns.Scan.SortedDeals(ns.Scan.vendorDeals, "profit")
    Eq(#deals, 2)
    local right = ns.UI.tabs.vendor.right
    local function Row(itemID)
        for _, frame in ipairs(client.frames) do
            if frame.item and frame.item.itemID == itemID and frame:IsVisible() then
                return frame
            end
        end
    end
    client:Click(Row(2398).button)
    client:Advance(1.5)
    client:Click(client:Find("Buy", right))
    client:Advance(1)
    Eq(ns.market.buys[1].src, "vendor")
    Eq(ns.market.buys[1].price, 91)
    client:Click(Row(7074).button)
    client:Advance(1.5)
    client:Click(client:Find("Buy", right))
    client:Advance(1)
    Eq(ns.market.buys[2].qty, 40)
    Eq(ns.market.buys[2].price, 80)
    Eq(ns.Ledger.Session("vendor").margin, 1 + 40 * 4 - 80)
    client:CloseAH()
    client:Give(2398, 0, 1) -- the player's own pair must survive
    client:Fire("MERCHANT_SHOW")
    local before = client.money
    client:Click(client:Find("Sell vendor buys"))
    Eq(client.money - before, 92 + 160)
    Eq(client.vendored, 41)
    Eq(#ns.Sell.VendorItems(), 0)
end)

Test("vendor scan stops paging once prices pass the maximum", function()
    local client, ns = Client({ page = 5 })
    for index = 1, 12 do
        client:Auction(20000 + index, 6, 50 * index)
    end
    ns.set.vendorMaxPrice = 100
    Open(client, ns, "vendor")
    client:Click(client:Find("Start Scan"))
    client:Advance(2)
    Eq(client.calls.RequestMoreBrowseResults, nil)
end)

----------------------------------------------------------------------------------------------------
-- Purse rules

Test("the automatic limit for one buy never falls as the purse grows", function()
    local client, ns = Client()
    local last = 0
    for money = 0, 5000000, 5000 do
        client.money = money
        local cap = ns.Scan.BuyCap()
        assert(cap >= last and cap <= money, money)
        last = cap
    end
    client.money = 130000
    assert(ns.Scan.BuyCap() >= 32500, "a quarter of 13g")
end)

Test("best gap: takes the cheap pile under a dear one, within budget", function()
    local tiers = { { price = 5, qty = 18 }, { price = 12, qty = 500 }, { price = 13, qty = 900 } }
    local gap = M.BestGap(tiers, 1000, 5, 100)
    Eq(gap.units, 18)
    Eq(gap.max, 5)
    Eq(gap.sell, 11)
    Eq(gap.profit, M.Net(198) - 90)
    Eq(M.BestGap(tiers, 50, 5, 100), nil, "too dear for the purse")
    Eq(M.BestGap({ { price = 5, qty = 100 }, { price = 9990000, qty = 1 } }, 1000, 5, 15).sell, 15, "one silly listing is no market")
    Eq(M.BestGap({}, 1000, 5, 100), nil)
    Eq(M.BestGap({ { price = 5, qty = 18 } }, 1000, 5, 100), nil, "nothing above to sell under")
end)

Test("a full scan finds a commodity gap with no price history", function()
    local client, ns = Client()
    client:Auction(17056, 0, 5, { count = 60 })
    client:Auction(17056, 0, 20, { count = 900 })
    Open(client, ns, "suffix")
    client:Click(client:Find("Full Scan"))
    client:Advance(30)
    local gaps = ns.Scan.Gaps()
    Eq(#gaps, 1)
    Eq(gaps[1].itemID, 17056)
    Eq(gaps[1].units, 60)
end)

Test("units bought for yourself count down and stay off the Post tab", function()
    local client, ns = Client()
    client:Auction(17056, 0, 18, { count = 300 })
    Open(client, ns, "dip")
    ns.UI.tabs.dip.Assign("17056")
    ns.Dip.Slot(1).max, ns.Dip.Slot(1).need = 47, 50
    client:Click(client:Find("Start Watch"))
    client:Advance(2)
    local plan = ns.Dip.Plan(1)
    local want = plan.buy.qty
    client:Click(client:Find("Buy " .. want))
    client:Advance(3)
    Eq(ns.market.buys[1].src, "self")
    Eq(ns.Dip.Slot(1).need, 50 - want)
end)

Test("a purse too small for a 24h deposit gets a shorter listing", function()
    local client, ns = Client()
    client:Give(15210, 5, 1)
    ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
    Open(client, ns, "post")
    client:Advance(3)
    local row = ns.Sell.rows[1]
    local location = ns.Sell.Location(row)
    client.money = 1e7
    local duration, full = ns.Sell.Afford(row, location, 1)
    Eq(duration, 3)
    client.money = full - 1
    assert(ns.Sell.Afford(row, location, 1) < 3, "shorter")
    client.money = 0
    Eq(ns.Sell.Afford(row, location, 1), nil)
end)

----------------------------------------------------------------------------------------------------
-- Dip Watch

local function Feathers(client)
    client:Auction(17056, 0, 18, { count = 300 })
    client:Auction(17056, 0, 24, { count = 300 })
    client:Auction(17056, 0, 38, { count = 400 })
    client:Auction(17056, 0, 63, { count = 3000 })
end

Test("dip watch buys a third in one click at the price shown", function()
    local client, ns = Client()
    Feathers(client)
    Open(client, ns, "dip")
    ns.UI.tabs.dip.Assign("17056")
    ns.Dip.Slot(1).max = 47
    client:Click(client:Find("Start Watch"))
    client:Advance(2)
    local plan = ns.Dip.Plan(1)
    Eq(plan.buy.eligible, 1000)
    Eq(plan.buy.qty, 330)
    Eq(plan.buy.total, 300 * 18 + 30 * 24)
    Eq(plan.wall.price, 63)
    Eq(plan.state, "IN RANGE")
    client:Click(client:Find("Buy 330"))
    client:Advance(1)
    Eq(client.calls.StartCommoditiesPurchase, 1)
    Eq(ns.market.buys[1].qty, 330)
    Eq(client.money, 1000000 - 6120)
    client:Advance(20)
    Eq(ns.Dip.Plan(1).buy.eligible, 670)
    Eq(ns.market.flow[17056].u, 0, "our own purchase is not market demand")
end)

Test("a dearer quote is turned down", function()
    local client, ns = Client()
    Feathers(client)
    Open(client, ns, "dip")
    ns.UI.tabs.dip.Assign("17056")
    ns.Dip.Slot(1).max = 47
    client:Click(client:Find("Start Watch"))
    client:Advance(2)
    client:Remove(client.auctions[1])
    client:Click(client:Find("Buy 330"))
    client:Advance(1)
    Eq(#ns.market.buys, 0)
    Eq(client.money, 1000000)
    Eq(client.calls.CancelCommoditiesPurchase, 1)
    assert(Status(client, ns):find("now costs"), Status(client, ns))
end)

Test("demand is learned from stock that disappears", function()
    local _, ns = Client()
    local before = { { price = 20, qty = 100 }, { price = 30, qty = 100 } }
    for _ = 1, 10 do
        ns.Dip.LearnFlow(17056, before, { { price = 20, qty = 90 }, { price = 30, qty = 100 } }, 60, 0)
    end
    Near(ns.Dip.Flow(17056), 600, 0.01)
    local price, _, how = ns.Dip.ResalePrice(17056, before, 0.1)
    Eq(price, 20)
    Eq(how, "flow")
    ns.Dip.LearnFlow(17056, before, {}, 5000, 0)
    Near(ns.Dip.Flow(17056), 600, 0.01, "a long gap teaches nothing")
end)

Test("a slot can buy a set amount for yourself", function()
    local client, ns = Client()
    Feathers(client)
    Open(client, ns, "dip")
    ns.UI.tabs.dip.Assign("17056")
    ns.Dip.Slot(1).max, ns.Dip.Slot(1).need = 47, 20
    client:Click(client:Find("Start Watch"))
    client:Advance(2)
    Eq(ns.Dip.Plan(1).buy.qty, 20)
end)

Test("dips appear after three scans an hour apart", function()
    local client, ns = Client()
    local stock = client:Auction(2835, 0, 20, { count = 500 })
    Open(client, ns, "suffix")
    for _ = 1, 3 do
        ns.Scan.Start("full")
        client:Advance(3700)
    end
    Eq(next(ns.Scan.dips), nil)
    stock.buyout = 5
    ns.Scan.Start("full")
    client:Advance(5)
    local dip = ns.Scan.dips[2835]
    Eq(dip.now, 5)
    ns.UI.Refresh()
    client:Advance(0.2)
    client:Click(client:Find("Watch"))
    Eq(ns.Dip.Slot(1).itemID, 2835)
    Eq(ns.set.mode, "dip")
end)

----------------------------------------------------------------------------------------------------
-- Posting and selling

Test("gear prices: suffix price, 1c under, hold back", function()
    local _, ns = Client()
    local set = { minProfitPct = 60, latePct = 10, maxOwn = 2, gearMinPrice = 2000 }
    local row = { suffix = "of the Owl", cost = 10000, src = "suffix", vendor = 100 }
    local sold = { price = 40000, src = "sold", count = 5 }
    local plan = ns.Sell.PriceGear(row, sold, {}, set)
    Eq(plan.price, 40000)
    Eq(plan.why, "suffix price")
    plan = ns.Sell.PriceGear(row, sold, { { "of the Owl", 30000 }, { "of the Bear", 500 } }, set)
    Eq(plan.price, 29999)
    Eq(plan.undercut, true)
    plan = ns.Sell.PriceGear(row, sold, { { "of the Owl", 12000 } }, set)
    Eq(plan.price, 40000, "one copy too cheap to follow: list behind it")
    Eq(plan.why, "at market, copy under")
    plan = ns.Sell.PriceGear(row, sold, { { "of the Owl", 12000 }, { "of the Owl", 30000 } }, set)
    Eq(plan.price, 29999, "and under the next one")
    plan = ns.Sell.PriceGear(row, sold, { { "of the Owl", 12000 }, { "of the Owl", 13000 } }, set)
    Eq(plan.hold, true, "two cheap copies: the market moved")
    Eq(plan.why, "held, copy at 1g 20s")
    plan = ns.Sell.PriceGear(row, { price = 12000, full = 15000, src = "est", count = 0 }, { { "of the Owl", 20000 } }, set)
    Eq(plan.price, 19999, "a guess goes up to just under the next copy")
    plan = ns.Sell.PriceGear(row, { price = 12000, full = 15000, src = "est", count = 0 }, { { "of the Owl", 90000 } }, set)
    Eq(plan.price, math.floor(M.FloorPrice(10000, 60) * 1.5), "but not all the way to an absurd one")
    plan = ns.Sell.PriceGear(row, { price = 40000, src = "sold", count = 5, lastOwn = 50000 }, {}, set)
    Eq(plan.price, 52500)
    Eq(plan.why, "last sale +5%")
    plan = ns.Sell.PriceGear(row, sold, { { "of the Owl", 35000, 0, "Me", 1 }, { "of the Owl", 36000, 0, "Me", 1 } }, set)
    Eq(plan.why, "2 listed at 3g 50s")
    plan = ns.Sell.PriceGear(row, nil, {}, set)
    Eq(plan.why, "start price")
    assert(M.Profit(10000, plan.price) >= 10000)
    plan = ns.Sell.PriceGear({ suffix = "of the Owl", cost = 500, src = "suffix", vendor = 100 }, { price = 1500, src = "sold", count = 3 }, {}, set)
    Eq(plan.hold, nil, "the minimum guards buying, not what is already bought")
    plan = ns.Sell.PriceGear({ suffix = "of the Owl", src = "other", vendor = 100 }, { price = 1500, src = "sold", count = 3 }, {}, set)
    Eq(plan.why, "under your gear minimum")
end)

Test("the whole loop: post, sell, see the profit, price from the sale", function()
    local client, ns = Client()
    client:Give(15210, 5, 1)
    client:Give(20001, 9, 1) -- not bought by us
    ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
    for _ = 1, 3 do
        ns.Market.AddSale("15210|of Shadow Wrath", 366432)
    end
    client:Auction(15210, 5, 400000)
    Open(client, ns, "post")
    client:Advance(3)
    Eq(#ns.Sell.rows, 2)
    Eq(ns.Sell.rows[2].queued, false, "own gear shows last and unticked")
    local row = ns.Sell.rows[1]
    Eq(row.price, 366432)
    Eq(row.queued, true)
    client:Click(client:Find("Post", ns.UI.tabs.post.right.children[1]))
    client:Advance(6)
    Eq(client.calls.PostItem, 1)
    Eq(row.posted, true)
    Eq(#ns.Ledger.owned, 1)
    local mine
    for _, auction in ipairs(client.auctions) do
        mine = auction.mine and auction or mine
    end
    Eq(mine.buyout, 366432)
    mine.sold = true
    ns.Ledger.QueryOwned(true)
    client:Advance(1)
    local count, amount = ns.Ledger.Totals()
    Eq(count, 1)
    Eq(amount, 348111)
    local day = ns.Ledger.Day()
    Eq(day.profit, 348111 - 65099)
    ns.Ledger.QueryOwned(true)
    client:Advance(1)
    Eq(ns.Ledger.Day().profit, day.profit, "a sale counts once")
    -- Taking the mail afterwards must not count it again.
    client.inbox[1] = { name = "Lunar Wand of Shadow Wrath", price = 366432 }
    client.G.TakeInboxMoney(1)
    Eq(ns.Ledger.Day().sales, 1)
    Eq(ns.Ledger.Own(15210, "of Shadow Wrath"), 0)
    Eq(ns.Market.Value(15210, "of Shadow Wrath").lastOwn, 366432)
end)

Test("sales made while logged out are read from the mail", function()
    local client, ns = Client()
    ns.Ledger.Bought({ key = "10210|of Shadow Wrath", itemID = 10210, price = 99999, src = "suffix" })
    ns.Ledger.Posted(77, { key = "10210|of Shadow Wrath", unit = 207368, qty = 1, t = ns.Now(), name = "Elegant Mantle of Shadow Wrath" })
    client.inbox[1] = { name = "Elegant Mantle of Shadow Wrath", price = 207368 }
    client.G.AutoLootMailItem(1)
    client.G.TakeInboxMoney(1)
    Eq(ns.Ledger.Day().sales, 1)
    Eq(ns.Ledger.Day().profit, 197000 - 99999)
end)

Test("other gear is listed only after ticking it", function()
    local client, ns = Client()
    client:Give(20001, 9, 1)
    client:Give(20002, 9, 1, true)
    ns.set.showFrom.other = true
    client:Auction(20001, 9, 5000)
    Open(client, ns, "post")
    client:Advance(3)
    Eq(#ns.Sell.rows, 1, "soulbound gear never shows")
    Eq(ns.Sell.rows[1].queued, false)
    Eq(ns.Sell.Next(), nil)
end)

Test("the game's post warning takes a second click", function()
    local client, ns = Client()
    client:Give(15210, 5, 1)
    ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
    client.warnPost = true
    Open(client, ns, "post")
    client:Advance(3)
    local card = ns.UI.tabs.post.right.children[1]
    client:Click(client:Find("Post", card))
    client:Advance(1)
    client:Click(client:Find("Confirm", card))
    client:Advance(1)
    Eq(client.calls.ConfirmPostItem, 1)
    Eq(ns.Sell.rows[1].posted, true)
end)

Test("dip stacks post as one listing", function()
    local client, ns = Client()
    client:Give(17056, 0, 20)
    client:Give(17056, 0, 20)
    ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 720, qty = 40, src = "dip" })
    client:Auction(17056, 0, 60, { count = 100 })
    client:Auction(17056, 0, 70, { count = 1000 })
    Open(client, ns, "post")
    client:Advance(3)
    Eq(#ns.Sell.rows, 1)
    Eq(ns.Sell.rows[1].qty, 40)
    Eq(ns.Sell.rows[1].cost, 18)
    Eq(ns.Sell.rows[1].duration, 2)
    Eq(ns.Sell.rows[1].price, 69)
end)

Test("cancel advice", function()
    local client, ns = Client()
    client:Auction(15210, 5, 300000, { mine = true, owner = "Me" })
    client:Auction(15210, 5, 290000)
    client:Auction(20001, 9, 9000, { mine = true, owner = "Me" })
    ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
    Open(client, ns, "cancel")
    client:Advance(5)
    local wand, robe
    for _, row in ipairs(ns.Sell.cancelRows) do
        if row.itemID == 15210 then wand = row else robe = row end
    end
    Eq(wand.advice, "cancel")
    Eq(robe.advice, "keep")
    client:Click(client:Find("Cancel Next"))
    client:Advance(1)
    Eq(client.calls.CancelAuction, 1)
    Eq(wand.cancelled, "done")
    Eq((ns.Sell.JudgeCancel({ price = 300000, cost = 200000 }, 250000, ns.set)), "keep", "chasing would break the profit rule")
end)

----------------------------------------------------------------------------------------------------
-- Saved data, tooltips, commands

Test("settings and prices survive a reload", function()
    local client, ns = Client()
    World.Fill(client)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    ns.set.minProfitPct = 45
    client:Fire("PLAYER_LOGOUT")
    local _, again = Client(nil, client.G.SuffixFlipDB)
    Eq(again.set.minProfitPct, 45)
    assert(again.Market.Suffixes(15210)["of Fiery Wrath"], "prices are indexed again")
end)

Test("a character keeps its market when the realm name comes and goes", function()
    local first, ns = Client({ realm = "" })
    Eq(ns.marketID, "Forever|Horde")
    ns.Market.AddSale("15210|of the Owl", 5000)
    local second, again = Client({ realm = "Realm 3" }, first.G.SuffixFlipDB)
    Eq(again.marketID, "Realm 3|Horde")
    Eq(#again.Market.Sales(15210, "of the Owl"), 1, "earlier data moves along")
    local _, third = Client({ realm = "" }, second.G.SuffixFlipDB)
    Eq(third.marketID, "Realm 3|Horde")
end)

Test("damaged settings fall back to defaults", function()
    local _, ns = Client(nil, { settings = { minProfitPct = "sixty", slots = 5 } })
    Eq(ns.set.minProfitPct, 60)
    Eq(type(ns.set.slots), "table")
end)

Test("tooltips and commands run", function()
    local client, ns = Client()
    WithSales(client, ns)
    client.G.C_Item.GetItemInfo(15210)
    client:Advance(1)
    client.G.GameTooltip:SetOwner()
    rawset(client.G.GameTooltip, "GetItem", function() return "x", client:Link(15210, 5) end)
    client.tooltipHook(client.G.GameTooltip)
    assert(client.Plain(client.G.GameTooltip.lines[1]):find("36g 64s 32c"), client.G.GameTooltip.lines[1])
    for _, command in ipairs({ "", "stats", "check", "goal 500", "tooltip", "thread 9", "value " .. client:Link(15210, 5), "nonsense" }) do
        client.G.SlashCmdList.SUFFIXFLIP(command)
    end
    Eq(ns.set.goal, 5000000)
    Eq(#ns.UI.SelfCheck(), 0)
end)

Test("LibAHTab is used when another addon ships it", function()
    local client, ns = Client()
    local made, shown
    client.G.LibStub = function(name)
        Eq(name, "LibAHTab-1-0")
        return { CreateTab = function(_, id, frame) made = { id, frame } frame:Hide() end, SetSelected = function(_, id) shown = id made[2]:Show() end }
    end
    client:OpenAH()
    ns.UI.Open()
    Eq(made[1], "SuffixFlip")
    Eq(shown, "SuffixFlip")
    Eq(ns.PanelShown(), true)
end)

----------------------------------------------------------------------------------------------------
-- Ways to lose gold, each found in review

local function Buyable(options)
    local client, ns = Client(options)
    client.money = 10000000
    local wand = WithSales(client, ns)
    ns.Items.Get(15210)
    Open(client, ns, "suffix")
    client:Advance(1)
    local deal = { itemID = 15210, suffix = "of Shadow Wrath", key = "15210|of Shadow Wrath", buy = 65099, pct = 400,
        itemKey = client.G.C_AuctionHouse.MakeItemKey(15210, 0, 5, 0), pass = true }
    return client, ns, wand, deal
end

local function InClick(client, fn, ...)
    client.clicking = true
    local results = { pcall(fn, ...) }
    client.clicking = false
    assert(results[1], results[2])
    return unpack(results, 2)
end

Test("our tab stays out of Blizzard's tab list", function()
    local client, ns = Client()
    Open(client, ns, "suffix")
    Eq(#client.G.AuctionHouseFrame.Tabs, 3)
    Eq(ns.PanelShown(), true)
end)

Test("a purchase that completes late is still recorded, once", function()
    local client, ns, _, deal = Buyable()
    ns.Buy.Check(deal, "suffix")
    client:Advance(1)
    local bid = client.G.C_AuctionHouse.PlaceBid
    local id
    client.G.C_AuctionHouse.PlaceBid = function(auctionID) id = auctionID end
    Eq(InClick(client, ns.Buy.Confirm), true)
    client:Advance(15)
    Eq(ns.Buy.pending, nil, "timed out")
    client:Fire("AUCTION_HOUSE_PURCHASE_COMPLETED", id)
    client:Fire("AUCTION_HOUSE_PURCHASE_COMPLETED", id)
    Eq(#ns.market.buys, 1)
    client.G.C_AuctionHouse.PlaceBid = bid
end)

Test("an unrelated error doesn't settle a purchase", function()
    local client, ns, _, deal = Buyable()
    ns.Buy.Check(deal, "suffix")
    client:Advance(1)
    InClick(client, ns.Buy.Confirm)
    client:Fire("AUCTION_HOUSE_SHOW_ERROR", 77)
    assert(ns.Buy.pending, "still waiting")
    client:Advance(1)
    Eq(#ns.market.buys, 1)
end)

Test("a late commodity purchase isn't credited to the next order", function()
    local client, ns = Client()
    client:Auction(17056, 0, 18, { count = 300 })
    client:Auction(2835, 0, 3, { count = 300 })
    Open(client, ns, "dip")
    client.G.C_AuctionHouse.ConfirmCommoditiesPurchase = function() end -- the server goes quiet
    Eq(InClick(client, ns.Buy.StartCommodity, { itemID = 17056, qty = 10, total = 180, src = "dip" }), true)
    client:Advance(20)
    Eq(ns.Buy.commodity, nil)
    Eq(InClick(client, ns.Buy.StartCommodity, { itemID = 2835, qty = 10, total = 30, src = "dip" }), false, "waits for the first")
    client:Fire("COMMODITY_PURCHASE_SUCCEEDED")
    Eq(#ns.market.buys, 1)
    Eq(ns.market.buys[1].itemID, 17056)
end)

Test("a passing deal that stopped passing is refused, a failing one only warned about", function()
    local client, ns, wand, deal = Buyable()
    ns.set.maxBuy = 70000
    wand.buyout = 200000
    local result
    ns.Buy.Check(deal, "suffix", function(check) result = check end)
    client:Advance(1)
    Eq(result.ok, nil)
    deal.pass, deal.buy = false, 200000
    ns.Buy.Check(deal, "suffix", function(check) result = check end)
    client:Advance(1)
    Eq(result.ok, true)
    assert(result.warning:find("Buy limit"), result.warning)
end)

Test("a price typed for one slot never lands in another", function()
    local client, ns = Client()
    Open(client, ns, "dip")
    ns.Dip.SetSlot(1, 17056, 20)
    ns.Dip.SetSlot(2, 2835, 3)
    local dip = ns.UI.tabs.dip
    dip.Select(1)
    client:Advance(0.2)
    local gold
    for _, frame in ipairs(client.frames) do
        if frame.kind == "EditBox" and frame:IsVisible() and frame.w == 39 then
            gold = gold or frame
        end
    end
    gold:SetFocus()
    gold:SetText("5")
    dip.Select(2)
    Eq(ns.Dip.Slot(1).max, 50020)
    Eq(ns.Dip.Slot(2).max, 3)
end)

Test("confirming a post lists nothing once the bags changed", function()
    local client, ns = Client()
    client:Give(20001, 9, 1)
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 3000, src = "suffix" })
    client.warnPost = true
    Open(client, ns, "post")
    client:Advance(3)
    local card = ns.UI.tabs.post.right.children[1]
    client:Click(client:Find("Post", card))
    client:Advance(1)
    Eq(client.popup, nil, "Blizzard's popup is out of the way")
    client.bags[0][1] = { itemID = 15210, suffix = 5, count = 1 }
    client:Click(client:Find("Confirm", card))
    client:Advance(1)
    Eq(client.calls.ConfirmPostItem, nil)
    Eq(ns.Sell.pending, nil)
end)

Test("old prices are checked again before posting", function()
    local client, ns = Client()
    client:Give(17056, 0, 40)
    ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 720, qty = 40, src = "dip" })
    local stock = client:Auction(17056, 0, 60, { count = 1000 })
    Open(client, ns, "post")
    client:Advance(3)
    client:Advance(3600)
    stock.buyout = 150
    client:Click(client:Find("Post", ns.UI.tabs.post.right.children[1]))
    client:Advance(3)
    Eq(client.calls.PostCommodity, nil)
    Eq(ns.Sell.rows[1].price, 150)
end)

Test("only what we bought is queued, and an untick survives a rescan", function()
    local client, ns = Client()
    client:Give(17056, 0, 200)
    client:Give(20001, 9, 1)
    client:Give(20001, 9, 1)
    ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 360, qty = 20, src = "dip" })
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 3000, src = "suffix" })
    client:Auction(17056, 0, 60, { count = 1000 })
    Open(client, ns, "post")
    client:Advance(3)
    local queued, robe, feathers = 0, nil, nil
    for _, row in ipairs(ns.Sell.rows) do
        if row.itemID == 20001 and row.queued then
            queued, robe = queued + 1, row
        end
        feathers = row.commodity and row or feathers
    end
    Eq(queued, 1, "one of the two robes is ours")
    Eq(feathers.qty, 20)
    for _, frame in ipairs(client.frames) do
        if frame.item == robe and frame.check then
            client:Click(frame.check)
        end
    end
    Eq(robe.queued, false)
    ns.Sell.ScanBags()
    client:Advance(3)
    for _, row in ipairs(ns.Sell.rows) do
        assert(row.id ~= robe.id or not row.queued, "stays unticked")
    end
end)

Test("never matches our own copy below cost", function()
    local _, ns = Client()
    local plan = ns.Sell.PriceGear({ suffix = "of the Owl", cost = 90000, src = "suffix", vendor = 100 }, { price = 400000, src = "sold", count = 5 },
        { { "of the Owl", 20000, 0, "Me", 1 } }, { minProfitPct = 60, maxOwn = 3, gearMinPrice = 2000 })
    Eq(plan.price, 400000)
end)

Test("bought at two prices, the dearer one sets the floor", function()
    local _, ns = Client()
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 10000, src = "suffix" })
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 90000, src = "suffix" })
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 200000, src = "disenchant" })
    local cost, src, units = ns.Ledger.Cost("20001|of the Owl")
    Eq(cost, 90000)
    Eq(src, "suffix")
    Eq(units, 2)
end)

Test("one sale seen in the list and in the mail counts once", function()
    local client, ns = Client()
    for id = 1, 2 do
        ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
        ns.Ledger.Posted(id, { key = "15210|of Shadow Wrath", unit = 366432, qty = 1, t = ns.Now(), name = "Lunar Wand of Shadow Wrath" })
    end
    ns.Ledger.Sold(1, 366432, 1)
    client.inbox[1] = { name = "Lunar Wand of Shadow Wrath", price = 366432 }
    client.G.TakeInboxMoney(1)
    Eq(ns.Ledger.Day().sales, 1)
    Eq(ns.Ledger.Own(15210, "of Shadow Wrath"), 1)
    client.G.TakeInboxMoney(1) -- the second copy's own mail
    Eq(ns.Ledger.Day().sales, 2)
    Eq(ns.Ledger.Own(15210, "of Shadow Wrath"), 0)
end)

Test("a commodity listing that sells in parts", function()
    local client, ns = Client()
    ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 5400, qty = 300, src = "dip" })
    ns.Ledger.Posted(9, { key = "17056|", unit = 40, qty = 300, t = ns.Now(), name = "Light Feather" })
    client.inbox[1] = { name = "Light Feather", price = 4000, count = 100 }
    client.G.TakeInboxMoney(1)
    client.G.TakeInboxMoney(1)
    Eq(ns.market.buys[1].left, 100)
    Eq(ns.Ledger.Day().profit, M.Net(4000) * 2 - 3600)
end)

Test("the vendor button leaves soulbound gear alone", function()
    local client, ns = Client()
    client:Give(20001, 9, 1, true)
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 200, src = "vendor" })
    ns.Items.Get(20001)
    client:Advance(1)
    Eq(#ns.Sell.VendorItems(), 0)
end)

Test("one odd hour doesn't move the usual price, and bait doesn't set ours", function()
    local client, ns = Client()
    for _, price in ipairs({ 20, 20, 20, 9990000, 20 }) do
        ns.Market.NewScan()
        ns.Market.Seen(17056, "", 0, 0, price, 100)
        client:Advance(3700)
    end
    Eq(ns.Market.Usual(17056), 20)
    local price = ns.Dip.ResalePrice(2835, { { price = 20, qty = 1 }, { price = 60, qty = 3000 }, { price = 9000, qty = 9000 } }, 24)
    Eq(price, 60)
    ns.Dip.LearnFlow(2835, { { price = 60, qty = 100 }, { price = 70, qty = 3000 } }, { { price = 60, qty = 90 } }, 600, 0)
    Eq(ns.Dip.Flow(2835), 60, "a dearer pile that vanished was pulled")
end)

Test("one silly dust listing doesn't make greens worth disenchanting", function()
    local client, ns = Client()
    ns.Items.Get(20001)
    client:Advance(1)
    ns.Market.NewScan()
    ns.Market.Seen(10940, "", 0, 0, 9990000, 1)
    ns.Market.Seen(10938, "", 0, 0, 500, 50)
    ns.Market.Seen(10939, "", 0, 0, 500, 50)
    ns.Market.Seen(10978, "", 0, 0, 500, 50)
    Eq(ns.Items.DisenchantValue(20001), nil)
end)

Test("a listing without a buyout stays off the list", function()
    local client, ns, wand, deal = Buyable()
    wand.buyout = 0
    ns.Market.Seen(15210, "of Shadow Wrath", 5, 0, 65099, 1)
    ns.Scan.RefreshDeals()
    Eq(#ns.Scan.deals, 1)
    ns.Buy.Check(deal, "suffix")
    client:Advance(1)
    ns.Market.NewScan()
    ns.Market.Seen(15210, "of Shadow Wrath", 5, 0, 65099, 1) -- the next pass sees the bid again
    ns.Scan.RefreshDeals()
    Eq(#ns.Scan.deals, 0)
end)

Test("a cancel that fails frees its row", function()
    local client, ns = Client()
    client:Auction(20001, 9, 5600, { mine = true, owner = "Me" })
    Open(client, ns, "cancel")
    client:Advance(3)
    client.G.C_AuctionHouse.CancelAuction = function() end
    local row = ns.Sell.cancelRows[1]
    InClick(client, ns.Sell.Cancel, row)
    client:Advance(12)
    Eq(row.cancelled, nil)
    Eq(ns.Sell.cancelling, nil)
end)

Test("a blocked wheel purchase switches the wheel off", function()
    local client, ns, _, deal = Buyable()
    ns.set.wheel = true
    ns.Buy.Check(deal, "suffix")
    client:Advance(1)
    client.G.C_AuctionHouse.PlaceBid = function() client:Fire("ADDON_ACTION_BLOCKED", "SuffixFlip", "PlaceBid()") end
    ns.Buy.Confirm()
    Eq(ns.set.wheel, false)
    Eq(ns.Buy.pending, nil)
end)

Test("the dip profit check asks for a second press", function()
    local client, ns = Client()
    client:Auction(17056, 0, 40, { count = 300 })
    client:Auction(17056, 0, 41, { count = 300 })
    Open(client, ns, "dip")
    ns.Dip.SetSlot(1, 17056, 47)
    client:Click(client:Find("Start Watch"))
    client:Advance(2)
    local label = "Buy " .. ns.Dip.Plan(1).buy.qty
    client:Click(client:Find(label))
    Eq(client.calls.StartCommoditiesPurchase, nil)
    client:Click(client:Find(label))
    Eq(client.calls.StartCommoditiesPurchase, 1)
end)

local OWL = "20001|of the Owl"

local function Robe(client, ns, price)
    ns.Ledger.Bought({ key = OWL, itemID = 20001, price = price or 3000, src = "suffix" })
end

local function QueuedRows(ns)
    local count = 0
    for _, row in ipairs(ns.Sell.rows) do
        count = count + (row.queued and not row.posted and 1 or 0)
    end
    return count
end

Test("the player's own robe isn't taken for the listed one after a login", function()
    local client, ns = Client()
    Robe(client, ns)
    client:Auction(20001, 9, 9100, { mine = true, owner = "Me" })
    client:Give(20001, 9, 1)
    Open(client, ns, "post")
    for _ = 1, 30 do
        Eq(QueuedRows(ns), 0)
        client:Advance(0.2)
    end
    Eq(ns.Sell.rows[1].src, "other")
end)

Test("a cancelled copy comes back as bought and is ready to repost", function()
    local client, ns = Client()
    ns.set.maxOwn = 2
    local ours = {}
    for index = 1, 2 do
        Robe(client, ns)
        ours[index] = client:Auction(20001, 9, 9100, { mine = true, owner = "Me" })
    end
    Open(client, ns, "cancel")
    client:Advance(3)
    for index = 1, 2 do
        InClick(client, ns.Sell.Cancel, ns.Sell.cancelRows[index])
        client:Advance(2)
        client:Give(20001, 9, 1)
    end
    ns.UI.Select("post")
    client:Advance(3)
    Eq(QueuedRows(ns), 2)
    Eq(ns.Sell.rows[1].cost, 3000)
end)

Test("posting stops at the most copies you want listed", function()
    local client, ns = Client()
    ns.set.maxOwn = 2
    for _ = 1, 5 do
        Robe(client, ns)
        client:Give(20001, 9, 1)
    end
    Open(client, ns, "post")
    client:Advance(3)
    for _ = 1, 5 do
        local row = ns.Sell.Next()
        if row then
            InClick(client, ns.Sell.Post, row)
            client:Advance(2)
        end
    end
    Eq(client.calls.PostItem, 2)
end)

Test("an unconfirmed post expires and never claims Blizzard's own post", function()
    local client, ns = Client()
    client:Give(20001, 9, 1)
    Robe(client, ns)
    client.warnPost = true
    Open(client, ns, "post")
    client:Advance(3)
    InClick(client, ns.Sell.Post, ns.Sell.Next())
    client:Advance(1)
    client:Fire("AUCTION_HOUSE_AUCTION_CREATED", 987)
    Eq(ns.market.posted[987], nil)
    assert(ns.Sell.pending)
    client:Advance(32)
    Eq(ns.Sell.pending, nil)
end)

Test("a link without a name waits instead of dropping the suffix", function()
    local _, ns = Client()
    local name, itemID = ns.Items.SuffixFromLink("|Hitem:20001::::::::19:1482:::1:12734::::::|h[]|h")
    Eq(name, nil)
    Eq(itemID, 20001)
    Eq((ns.Items.SuffixFromLink("|Hitem:17056::::::::19:1482:::::::::|h[]|h")), "")
end)

Test("part of a commodity listing sells: price, bags and cancel all add up", function()
    local function Feathers()
        local client, ns = Client()
        ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 5400, qty = 300, src = "dip" })
        ns.Ledger.Listed(9, { key = "17056|", unit = 40, qty = 300, t = ns.Now(), name = "Light Feather" }, 7200)
        ns.Ledger.loaded = true
        client.inbox[1] = { name = "Light Feather", price = 4000, count = 100 }
        return client, ns
    end
    local client, ns = Feathers()
    client.G.TakeInboxMoney(1)
    ns.Ledger.Sold(9, 12000, 300)
    Eq(ns.Ledger.Day().sold, M.Net(4000) + M.Net(8000))
    client, ns = Feathers()
    ns.Ledger.owned[1].quantity = 200 -- 100 sold, mail unread
    Eq(ns.Ledger.Unlisted()["17056|"], 0, "none in the bags are ours")
    client:Fire("AUCTION_CANCELED", 9)
    Eq(ns.Ledger.Unlisted()["17056|"], 200)
    client.G.TakeInboxMoney(1)
    Eq(ns.market.buys[1].left, 200)
    Eq(ns.Ledger.Unlisted()["17056|"], 200)
end)

Test("a tick on your own item ends once it is posted", function()
    local client, ns = Client()
    client:Give(17056, 0, 20)
    client:Auction(17056, 0, 60, { count = 1000 })
    Open(client, ns, "post")
    client:Advance(3)
    local row = ns.Sell.rows[1]
    Eq(row.queued, false)
    row.queued, row.userQueued = true, true
    InClick(client, ns.Sell.Post, row)
    client:Advance(2)
    client:Give(17056, 0, 20)
    client:Click(client:Find("Rescan Bags"))
    client:Advance(3)
    Eq(ns.Sell.rows[1].queued, false)
end)

Test("a held item queues itself when its price becomes fine", function()
    local client, ns = Client()
    client:Give(20001, 9, 1)
    Robe(client, ns)
    local cheap = { client:Auction(20001, 9, 300), client:Auction(20001, 9, 310) }
    Open(client, ns, "post")
    client:Advance(3)
    Eq(ns.Sell.Next(), nil)
    for _, auction in ipairs(cheap) do
        ns.market.snap[20001].a[auction.id] = nil
    end
    ns.Sell.Reprice(ns.Sell.rows[1])
    assert(ns.Sell.Next())
end)

Test("bought items are priced before the player's own", function()
    local client, ns = Client()
    client:Give(15210, 5, 1)
    client:Give(20003, 5, 1)
    client:Give(20001, 9, 1)
    Robe(client, ns)
    local first
    local search = client.G.C_AuctionHouse.SendSellSearchQuery
    client.G.C_AuctionHouse.SendSellSearchQuery = function(key, ...)
        first = first or key.itemID
        return search(key, ...)
    end
    Open(client, ns, "post")
    client:Advance(5)
    Eq(first, 20001)
end)

Test("a dip nobody else lists still gets a price", function()
    local client, ns = Client()
    client:Give(17056, 0, 40)
    ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 720, qty = 40, src = "dip" })
    Open(client, ns, "post")
    client:Advance(3)
    Eq(ns.Sell.rows[1].why, "none listed, start price")
    assert(ns.Sell.rows[1].price >= 36)
    Eq(ns.Sell.rows[1].queued, true)
end)

Test("a dear row of another item level doesn't wipe out a cheap vendor deal", function()
    local client, ns = Client()
    ns.Items.Get(2398)
    client:Advance(1)
    Open(client, ns, "vendor")
    local base = client.G.C_AuctionHouse.GetBrowseResults
    client.G.C_AuctionHouse.GetBrowseResults = function()
        local rows = base()
        for index, price in ipairs({ 50, 5000 }) do
            rows[#rows + 1] = { itemKey = { itemID = 2398, itemLevel = index * 10, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = price, totalQuantity = 1 }
        end
        return rows
    end
    client:Click(client:Find("Start Scan"))
    client:Advance(3)
    Eq(#ns.Scan.SortedDeals(ns.Scan.vendorDeals, "profit"), 1)
end)

Test("gear whose key is still loading isn't filed as plain", function()
    local client, ns = Client()
    ns.Items.Get(20001)
    client:Advance(1)
    client.G.C_AuctionHouse.GetItemKeyInfo = function() return nil end
    Eq(ns.Items.SuffixName({ itemID = 20001, itemLevel = 20, itemSuffix = 0 }), nil)
end)

Test("a partial auction list doesn't make listed copies look unsold", function()
    local client, ns = Client()
    Robe(client, ns)
    client:Give(20001, 9, 1)
    client.ownedPartial = true
    Open(client, ns, "post")
    client:Advance(3)
    Eq(QueuedRows(ns), 0)
    client.ownedPartial = false
    client:Fire("OWNED_AUCTIONS_UPDATED")
    client:Advance(3)
    Eq(QueuedRows(ns), 1)
end)

Test("a list that never reports complete still works after a wait", function()
    local client, ns = Client()
    Robe(client, ns)
    client:Give(20001, 9, 1)
    client.ownedPartial = true
    Open(client, ns, "post")
    client:Advance(30)
    Eq(QueuedRows(ns), 1)
end)

Test("prices are whole silver where the client wants that", function()
    local client, ns = Client()
    client.noCopper = true
    Robe(client, ns)
    client:Give(20001, 9, 1)
    client:Auction(20001, 9, 9100)
    Open(client, ns, "post")
    client:Advance(3)
    Eq(ns.Sell.rows[1].price, 9000)
end)

Test("ties and small undercuts follow the Cancel tab's settings", function()
    local _, ns = Client()
    local Judge = ns.Sell.JudgeCancel
    local set = { minProfitPct = 60, cancelTied = true, cancelIgnorePct = 0, cancelMaxLoss = 2 }
    Eq((Judge({ price = 5000, cost = 1000 }, 5000, set, 0, 0, true)), "cancel")
    Eq((Judge({ price = 5000, cost = 1000 }, 5000, set, 0, 0, false)), "keep")
    set.cancelTied, set.cancelIgnorePct = false, 5
    Eq((Judge({ price = 5000, cost = 1000 }, 5000, set, 0, 0, true)), "keep")
    Eq((Judge({ price = 5000, cost = 1000 }, 4900, set, 0, 0)), "keep")
    Eq((Judge({ price = 5000, cost = 1000 }, 4500, set, 0, 0)), "cancel")
end)

Test("buying out a pile never makes a silly listing the resale price", function()
    local client, ns = Client()
    for price, count in pairs({ [20] = 200, [22] = 300, [25] = 300, [30] = 200, [41760] = 20 }) do
        client:Auction(17056, 0, price, { count = count })
    end
    Open(client, ns, "suffix")
    client:Click(client:Find("Full Scan"))
    client:Advance(30)
    Eq(#ns.Scan.Gaps(), 0)
    ns.UI.tabs.dip.Watch(17056, 30, { pct = 100 })
    client:Advance(8)
    local plan = ns.Dip.Plan(1)
    Eq(plan.buy.qty, 1000)
    Eq(plan.resale, 25)
    Eq(plan.pays, false)
end)

Test("an ordinary ladder is no gap", function()
    local _, ns = Client()
    local tiers = { { price = 20, qty = 100 }, { price = 22, qty = 200 }, { price = 24, qty = 200 }, { price = 26, qty = 200 },
        { price = 28, qty = 150 }, { price = 30, qty = 100 }, { price = 35, qty = 60 }, { price = 60, qty = 40 } }
    local gap = M.BestGap(tiers, 1e6, 5, ns.Dip.Reference(17056, tiers))
    assert(not gap or gap.pct < 20, gap and gap.pct)
end)

Test("one commodity can't tie up more than one buy's worth of gold", function()
    local client, ns = Client()
    client:Auction(17056, 0, 100, { count = 5000 })
    client:Auction(17056, 0, 300, { count = 9000 })
    client.money = 1000000
    Open(client, ns, "dip")
    ns.UI.tabs.dip.Assign("17056")
    ns.Dip.Slot(1).max = 100
    client:Click(client:Find("Start Watch"))
    client:Advance(2)
    Eq(ns.Scan.BuyCap(), 125000)
    Eq(ns.Dip.Plan(1).buy.total, 125000)
    ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 125000, qty = 1250, src = "dip" })
    client.money = 875000
    Eq(ns.Dip.Plan(1).buy.qty, 0)
    local ok, reason = ns.Dip.Buy(1)
    Eq(ok, false)
    assert(reason:find("limit"), reason)
    ns.Dip.Slot(1).need = 2000
    Eq(ns.Dip.Plan(1).buy.qty, 2000, "what you want for yourself has no such limit")
end)

Test("a deal has to survive losing its deposit a few times", function()
    local client, ns = Client()
    ns.Items.Get(15210)
    client:Advance(1)
    local item = ns.Items.Get(15210)
    ns.market.price["15210|of Shadow Wrath"] = { p = 20000, q = 1, t = ns.Now(), n = 0 }
    for _ = 1, 3 do
        ns.Market.AddSale("15210|of Shadow Wrath", 40000)
    end
    ns.db.deposits = { [3] = 500 / item.v }
    Eq(ns.Scan.Appraise(15210, "of Shadow Wrath", 20000).fails.profit, nil)
    ns.db.deposits[3] = 5000 / item.v
    local deal = ns.Scan.Appraise(15210, "of Shadow Wrath", 20000)
    assert(deal.pct > 60 and deal.fails.profit:find("lost deposits"), deal.fails.profit)
end)

Test("no more gear once half of everything is in gear", function()
    local client, ns = Client()
    client.money = 1000000
    for _ = 1, 3 do
        ns.Market.AddSale("15210|of Shadow Wrath", 400000)
    end
    ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 900000, src = "suffix" })
    Eq(ns.Scan.Appraise(15210, "of Shadow Wrath", 40000).fails.gold, nil)
    ns.Ledger.Bought({ key = "20002|of the Owl", itemID = 20002, price = 200000, src = "suffix" })
    assert(ns.Scan.Appraise(15210, "of Shadow Wrath", 40000).fails.gold:find("in gear"))
end)

Test("seen sales can't lift a name past 1.5x its estimate until one is ours", function()
    local client, ns = Client()
    ns.Items.Get(15210)
    client:Advance(1)
    for index, name in ipairs({ "of the Owl", "of the Bear", "of the Eagle", "of Spirit" }) do
        ns.Market.Seen(15210, name, index, 0, 10000, 1)
    end
    ns.Items.Get(15210)
    local estimate = ns.Market.Value(15210, "of Shadow Wrath").full
    for _ = 1, 3 do
        ns.Market.AddSale("15210|of Shadow Wrath", estimate * 2)
    end
    Eq(ns.Market.Value(15210, "of Shadow Wrath").price, math.floor(estimate * 1.5))
    ns.Market.AddSale("15210|of Shadow Wrath", estimate * 2, true)
    Eq(ns.Market.Value(15210, "of Shadow Wrath").price, estimate * 2)
end)

Test("an estimate is Ready only when trusted, worth 2x and cheap for the purse", function()
    local client, ns = Client()
    client.money = 1000000
    for index, name in ipairs({ "of the Owl", "of the Bear", "of the Eagle", "of Spirit" }) do
        ns.Market.Seen(15210, name, index, 0, 100000, 1)
    end
    ns.Items.Get(15210)
    client:Advance(1)
    assert(ns.Scan.Appraise(15210, "of Shadow Wrath", 90000).fails.sales)
    ns.set.trustEst = true
    Eq(ns.Scan.Appraise(15210, "of Shadow Wrath", 90000).fails.sales, nil)
    assert(ns.Scan.Appraise(15210, "of Shadow Wrath", 110000).fails.sales, "over a tenth of the purse")
end)

Test("after a day in hand gear settles for a smaller profit", function()
    local _, ns = Client()
    local set = { minProfitPct = 60, latePct = 10, maxOwn = 2, gearMinPrice = 2000 }
    local copies = { { "of the Owl", 14000 }, { "of the Owl", 14100 } }
    local row = { suffix = "of the Owl", cost = 10000, src = "suffix", vendor = 100 }
    local value = { price = 40000, src = "sold", count = 5 }
    Eq(ns.Sell.PriceGear(row, value, copies, set).hold, true)
    row.late = true
    local plan = ns.Sell.PriceGear(row, value, copies, set)
    Eq(plan.hold, nil)
    Eq(plan.price, 13999)
end)

Test("a cancel must cost little and happens once a day per name", function()
    local _, ns = Client()
    local Judge = ns.Sell.JudgeCancel
    Eq((Judge({ price = 50000, cost = 10000 }, 45000, ns.set, 0, 900)), "cancel")
    Eq((Judge({ price = 50000, cost = 10000 }, 45000, ns.set, 0, 1100)), "keep")
    Eq((Judge({ price = 50000, cost = 10000 }, 45000, ns.set, 0, 900, nil, true)), "keep")
    Eq((Judge({ price = 100, cost = 20, quantity = 500 }, 90, ns.set, 0, 900)), "cancel", "a stack shares its deposit")
end)

Test("mail without the suffix still finds the sale", function()
    local client, ns = Client()
    ns.Items.Get(15210)
    client:Advance(1)
    ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix" })
    ns.Ledger.Posted(1, { key = "15210|of Shadow Wrath", unit = 366432, qty = 1, t = ns.Now(), name = "Lunar Wand of Shadow Wrath" })
    client.inbox[1] = { name = "Lunar Wand", price = 366432 }
    client.G.TakeInboxMoney(1)
    Eq(ns.Ledger.Own(15210, "of Shadow Wrath"), 0)
end)

Test("estimates prefer the item's sale average when TSM has one", function()
    local client, ns = Client()
    World.Fill(client)
    Open(client, ns, "suffix")
    client:Click(client:Find("Start Scan"))
    client:Advance(10)
    client.G.TSM_API = {
        ToItemString = function(link) return "i:" .. link:match("item:(%d+)") end,
        GetCustomPriceValue = function(source) return source == "DBRegionSaleAvg" and 1000 or 5000 end,
    }
    local value = ns.Market.Value(20001, "of Shadow Wrath")
    Eq(value.src, "est")
    Eq(value.base, 1000)
end)

----------------------------------------------------------------------------------------------------

print(("%d passed, %d failed"):format(passed, #failed))
for _, text in ipairs(failed) do
    print("FAIL " .. text)
end
os.exit(#failed == 0 and 0 or 1)
