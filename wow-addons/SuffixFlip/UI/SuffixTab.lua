-- The main engine: suffix gear listed at the plain item's price.
local _, ns = ...

local W, M, UI = ns.W, ns.Math, ns.UI

local tab = { id = "suffix", label = "Suffix", width = 58, startText = "Start Scan", stopText = "Stop Scan" }
local card, ready, others, readyTitle, othersTitle, stats, fields = {}, nil, nil, nil, nil, nil, {}
local target -- the deal in the card
local message = ""

tab.start = function()
    ns.Dip.Stop()
    ns.Scan.Start("suffix")
end
tab.stop = function() ns.Scan.Stop() end
tab.running = function() return ns.Scan.Running() == "suffix" end

local function Split()
    local pass, rest = {}, {}
    for _, deal in ipairs(ns.Scan.deals) do
        table.insert(deal.pass and pass or rest, deal)
    end
    return pass, rest
end
tab.Split = Split

local function Checked(deal)
    local check = ns.Buy.checked
    return check and check.kind == "suffix" and deal and check.deal.key == deal.key and check or nil
end

-- One button does both steps: the first press checks the live price, the second buys.
local function Press(deal)
    if not deal or ns.Buy.pending then
        return
    end
    W.Commit()
    if Checked(deal) then
        local ok, reason = ns.Buy.Confirm()
        if not ok then
            message = reason
        end
    else
        target = deal
        message = "Checking the live price..."
        ns.Buy.Check(deal, "suffix", function(check)
            message = check.ok and (check.warning and W.Color(W.RED, "Careful: " .. check.warning .. ". ") or "Live price checked. ")
                .. "Press again to buy." or W.Color(W.RED, check.reason)
        end)
    end
    UI.Dirty()
end
tab.Press = Press

local function Choose()
    -- Keep showing what the player is acting on; otherwise offer the best deal that passes.
    if target and (Checked(target) or ns.Queue.Has("check") or ns.Buy.pending) then
        return target
    end
    if target then
        for _, deal in ipairs(ns.Scan.deals) do
            if deal.key == target.key then
                target = deal
                return deal
            end
        end
    end
    target = nil
    return (Split())[1]
end

ns.Listen("BOUGHT", function(ok, check)
    if check.kind == "suffix" then
        message = ok and W.Color(W.GREEN, "Bought " .. ns.Items.DisplayName(check.itemID, check.suffix)) or W.Color(W.RED, ns.status[1])
        target = nil
    end
end)

tab.OnWheel = UI.Wheel(function()
    Press(Choose())
end)

local function SellsText(deal)
    local fails = deal.fails
    local count
    if deal.value.src == "est" then
        count = "(est)"
    else
        count = ("(%d/%d)"):format(deal.value.count, deal.listed or 0)
    end
    return ("%s %s"):format(fails.sell and W.Color(W.RED, M.Plain(deal.sell, 2)) or M.Coins(deal.sell, 2), W.Color(fails.sales and W.RED or W.GREY, count))
end

local function Fill(deal)
    local fails = deal.fails
    return {
        W.ItemName(deal.itemID, deal.suffix),
        (fails.buy or fails.gold) and W.Color(W.RED, M.Plain(deal.buy, 2)) or M.Coins(deal.buy, 2),
        SellsText(deal),
        W.Color(fails.profit and W.RED or W.GREEN, ("+%d%%"):format(deal.pct)),
        M.Coins(deal.profit, 2, true),
        W.Color(fails.own and W.RED or W.GREY, tostring(deal.own)),
    }
end

local function Explain(deal)
    local value = deal.value
    local lines = {}
    if value.src == "est" then
        lines[1] = ((value.sales and "Estimate: the item sells for around %s (TSM)" or "Estimate: other suffixes sit around %s")
            .. ", this one is worth about %.1fx, less %d%% to be careful."):format(M.Plain(value.base), value.mult, ns.set.estimateHaircut)
    elseif value.src == "tsm" then
        lines[1] = "Resale price: TradeSkillMaster's region sale average."
    else
        lines[1] = ("Resale price: from %d sales seen, %d of them yours."):format(value.count, value.own or 0)
    end
    if deal.capped then
        lines[#lines + 1] = ("Held under the next copy at %s."):format(M.Plain(deal.nextCopy))
    end
    lines[#lines + 1] = ("Seen %s ago. Each listing takes a deposit of %s, lost if it doesn't sell."):format(
        M.Ago(ns.Now() - deal.seen), M.Plain(ns.Scan.Deposit(deal.itemID)))
    for _, reason in pairs(deal.fails) do
        lines[#lines + 1] = W.Color(W.RED, "Misses: " .. reason)
    end
    return lines
end

local function Link(deal)
    return deal.itemKey
end

local columns = {
    { "Item", 6, 206, "LEFT", sort = function(d) return ns.Items.DisplayName(d.itemID, d.suffix) end },
    { "Now", 214, 72, "RIGHT", sort = function(d) return d.buy end },
    { "Sells at (sold/listed)", 288, 126, "RIGHT", sort = function(d) return d.sell end },
    { "Profit", 416, 48, "RIGHT", sort = function(d) return d.pct end },
    { "Gold", 466, 62, "RIGHT", sort = function(d) return d.profit end },
    { "Own", 528, 26, "RIGHT" },
}

local function MakeList(parent, y, rows)
    return W.List(parent, 2, y, 608, columns, {
        rows = rows, fill = Fill, explain = Explain, tooltip = Link,
        button = { "Check", 556, 44, Press, function(deal)
            if Checked(deal) then
                return W.Color(W.GREEN, "Buy"), true
            end
            return "Check", ns.Buy.pending == nil
        end },
    })
end

function tab.Create(left, right)
    local set = ns.set
    W.Text(left, W.Color(W.GOLD, "Ready to buy if all pass"), 8, 9)
    W.Text(left, "Post at or under", 8, 28)
    fields[1] = W.Money(left, 8, 41, function() return set.maxResale end, function(v) set.maxResale = v UI.Changed() end)
    W.Text(left, "Buy at or under", 8, 67)
    fields[2] = W.Money(left, 8, 80, function() return set.maxBuy end, function(v) set.maxBuy = v UI.Changed() end)
    W.Text(left, "Profit at least", 8, 109)
    fields[3] = W.Number(left, 100, 104, 40, function() return set.minProfitPct end, function(v) set.minProfitPct = v UI.Changed() end, 1, 9999)
    W.Text(left, "%", 144, 109)
    W.Text(left, "Sales seen at least", 8, 131)
    fields[4] = W.Number(left, 116, 126, 32, function() return set.minSales end, function(v) set.minSales = v UI.Changed() end, 0, 99)
    W.Text(left, "Gold in one buy", 8, 153)
    fields[5] = W.Number(left, 100, 148, 40, function() return set.maxPctPerBuy end, function(v) set.maxPctPerBuy = v UI.Changed() end, 0, 100)
    W.Text(left, "%", 144, 153)
    W.Text(left, "Own at most", 8, 175)
    fields[6] = W.Number(left, 116, 170, 32, function() return set.maxOwn end, function(v) set.maxOwn = v UI.Changed() end, 1, 99)

    fields[7] = W.Check(left, "Learn sales while scanning", 5, 194, function() return set.learnSales end, function(v) set.learnSales = v end,
        "Between passes, looks at single auctions and records the ones that vanish before they could expire.")
    fields[8] = W.Check(left, "Count vanished as sold", 5, 214, function() return set.countVanished end, function(v) set.countVanished = v UI.Changed() end,
        "A vanished auction was bought or cancelled. Untick to trust only your own sales.")
    fields[9] = W.Check(left, "Rare items too", 5, 234, function() return set.includeRare end, function(v) set.includeRare = v end)
    fields[10] = W.Check(left, "Wheel buys", 5, 254, function() return set.wheel end, function(v) set.wheel = v UI.Dirty() end,
        "Over the card, one notch checks the live price and the next one buys. On the Post tab, each notch posts one.")
    fields[11] = W.Check(left, "Trust estimates of 2x", 5, 274, function() return set.trustEst end, function(v) set.trustEst = v UI.Changed() end,
        "Lets an estimate count as Ready without sales, for names worth at least twice the plain item and with a tenth of your gold at most. "
        .. "It fills the first days, and it is only as good as the table on the Names tab.")
    W.Text(left, "0 = off, or automatic for gold in one buy. Red misses a rule. \"est\" is a guess.",
        8, 300, "GameFontDisableSmall", 148)
    stats = W.Text(left, "", 8, 346, "GameFontHighlightSmall", 150)

    local top = W.Panel(right, 0, 0, UI.RIGHT_W, 116)
    card.frame = top
    top:EnableMouseWheel(true)
    top:SetScript("OnMouseWheel", tab.OnWheel)
    card.title = W.Text(top, "Next buy", 10, 8, "GameFontDisableSmall")
    card.wheel = W.Text(top, "", 434, 8, "GameFontDisableSmall", 170, "RIGHT", 1)
    card.name = W.Text(top, "", 10, 22, "GameFontNormalLarge", 594, "LEFT", 1)
    for index, label in ipairs({ "Buy now", "Sells at", "Profit after cut", "Sales seen", "Own" }) do
        W.Text(top, label, ({ 10, 120, 230, 410, 500 })[index], 46, "GameFontDisableSmall")
    end
    card.buy = W.Text(top, "", 10, 60, "GameFontHighlight", 108, "LEFT", 1)
    card.sell = W.Text(top, "", 120, 60, "GameFontHighlight", 108, "LEFT", 1)
    card.profit = W.Text(top, "", 230, 60, "GameFontHighlight", 176, "LEFT", 1)
    card.sales = W.Text(top, "", 410, 60, "GameFontHighlight", 86, "LEFT", 1)
    card.own = W.Text(top, "", 500, 60, "GameFontHighlight", 60, "LEFT", 1)
    card.note = W.Text(top, "", 10, 84, "GameFontHighlightSmall", 420, "LEFT", 2)
    card.press = W.Button(top, "Check", 440, 86, 80, function() Press(Choose()) end, 22)
    card.skip = W.Button(top, "Skip", 524, 86, 80, function()
        local deal = Choose()
        if deal then
            ns.Buy.checked = nil
            ns.Queue.Release()
            target, message = nil, ""
            ns.Scan.Skip(deal.key, deal.buy)
        end
    end, 22)

    local bottom = W.Panel(right, 0, 120, UI.RIGHT_W, 320)
    readyTitle = W.Text(bottom, "", 8, 7, "GameFontNormalSmall")
    ready = MakeList(bottom, 20, 6)
    othersTitle = W.Text(bottom, "", 8, 156, "GameFontHighlightSmall")
    others = MakeList(bottom, 169, 7)
end

-- Says why nothing is ready, since an empty card explains nothing.
function tab.Hint()
    local loading = ns.Items.Waiting()
    if #ns.Scan.deals == 0 and not tab.running() then
        return "Press Start Scan."
    elseif loading > 20 then
        return ("Loading %d item names, prices follow."):format(loading)
    elseif GetMoney() < 10000 then
        return ("You can spend %s on one item. Vendor and Dip Watch suit a small purse better."):format(M.Plain(ns.Scan.BuyCap()))
    end
    return "Ready needs 3 sales seen of the same name, often a day of scanning. You can still Check the rows below."
end

function tab.Refresh()
    for _, field in ipairs(fields) do
        field:Refresh()
    end
    local pass, rest = Split()
    readyTitle:SetText(("Ready (%d)"):format(#pass))
    othersTitle:SetText(("Worth a look (%d)"):format(#rest))
    ready:SetData(pass)
    others:SetData(rest)

    local deal = Choose()
    local check = Checked(deal)
    local shown = check and check.fresh or deal
    card.wheel:SetText(ns.set.wheel and "Wheel: " .. W.Color(W.GREEN, deal and "armed" or "idle") or "Wheel: off")
    if deal then
        local item = ns.Items.Get(deal.itemID)
        card.name:SetText(W.ItemName(deal.itemID, deal.suffix) .. W.Color(W.GREY, item and item.l and item.l > 0 and "  " .. item.l or ""))
        card.buy:SetText(M.Coins(shown.buy))
        card.sell:SetText(M.Coins(shown.sell))
        card.profit:SetText(W.Color(shown.profit > 0 and W.GREEN or W.RED, ("%s (%+d%%)"):format(M.Coins(shown.profit, nil, true), shown.pct)))
        card.sales:SetText(deal.value.src == "est" and W.Color(W.RED, "none, est") or ("%d/%d"):format(deal.value.count, deal.listed or 0))
        card.own:SetText(tostring(deal.own))
        card.press:SetText(check and W.Color(W.GREEN, "Buy") or "Check")
        card.press:SetEnabled(ns.Buy.pending == nil and not ns.Queue.Has("check"))
        card.skip:SetEnabled(ns.Buy.pending == nil)
        card.note:SetText(message)
    else
        card.name:SetText(W.Color(W.GREY, "Nothing passes every rule yet."))
        for _, key in ipairs({ "buy", "sell", "profit", "sales", "own" }) do
            card[key]:SetText("")
        end
        card.press:SetText("Check")
        card.press:SetEnabled(false)
        card.skip:SetEnabled(false)
        card.note:SetText(message ~= "" and message or tab.Hint())
    end

    local held, total = ns.Ledger.Summary(), GetMoney()
    local session, followed = ns.Ledger.Session("suffix"), 0
    for _ in pairs(ns.market.snap) do
        followed = followed + 1
    end
    stats:SetText(("Gear flips: ~%d%% of capital\n\nBought: %d\nSpent: %s\nResale: %s\nItems followed: %d"):format(
        held.gearCost / math.max(1, held.openCost + total) * 100, session.bought, M.Coins(session.spent),
        W.Color(W.GREEN, M.Coins(session.resale, nil, true)), followed))
end

UI.Register(tab)
