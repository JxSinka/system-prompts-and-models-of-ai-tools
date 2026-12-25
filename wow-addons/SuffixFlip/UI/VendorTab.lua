-- Items listed under what any merchant pays, items worth disenchanting, and the linen bag craft.
local _, ns = ...

local W, M, UI = ns.W, ns.Math, ns.UI

local tab = { id = "vendor", label = "Vendor", width = 62 }
local vendorList, deList, vendorTitle, deTitle, craftText, stats, note, fields = nil, nil, nil, nil, nil, nil, nil, {}
local message = ""
local order -- a commodity batch waiting for its second click
local pausedUntil = 0

tab.start = function()
    ns.Dip.Stop()
    ns.Scan.Start("vendor")
end
tab.stop = function() ns.Scan.Stop() end
tab.running = function() return ns.Scan.Running() == "vendor" end

local function Ready(deal)
    if order and order.deal == deal.id then
        return true
    end
    local check = ns.Buy.checked
    return check and check.kind ~= "suffix" and check.deal.id == deal.id
end

local function CheckCommodity(deal, kind)
    order = nil
    message = "Checking the stock..."
    ns.Queue.Clear("check")
    local worth = kind == "vendor" and deal.vendor or deal.value
    ns.Buy.SearchCommodity(deal.itemID, "check", true, function(ok, tiers)
        if not ok then
            message = W.Color(W.RED, "The auction house did not answer.")
        else
            local plan = M.PlanBuy(tiers, worth - math.max(1, ns.set.vendorMinProfit), 100, M.Spendable(GetMoney(), ns.set.reservePct))
            if plan.qty > 0 then
                order = {
                    deal = deal.id, itemID = deal.itemID, qty = plan.qty, total = plan.total, src = kind, vendor = deal.vendor,
                    at = GetTime(),
                }
                ns.Queue.Hold(20)
                message = ("%d for %s, the vendor pays %s. Press again to buy."):format(plan.qty, M.Plain(plan.total), M.Plain(plan.qty * worth))
            else
                message = W.Color(W.RED, "Gone, or more than you can spend.")
                ns.Scan.vendorDeals[deal.id] = nil
            end
        end
        UI.Dirty()
    end)
end

local function Press(deal, kind)
    W.Commit()
    local commodity = ns.Items.IsCommodity(deal.itemKey)
    if order and order.deal == deal.id then
        local current = order
        order = nil
        if GetTime() - current.at > 30 then
            message = "That check is old, check again."
        else
            local ok, reason = ns.Buy.StartCommodity(current)
            message = ok and "Buying..." or W.Color(W.RED, reason)
            if ok then
                ns.Scan.vendorDeals[deal.id] = nil
            end
        end
    elseif Ready(deal) then
        local ok, reason = ns.Buy.Confirm()
        message = ok and "Buying..." or W.Color(W.RED, reason)
    elseif commodity == nil then
        message = "Still loading that item, press again in a second."
    elseif commodity then
        CheckCommodity(deal, kind)
    else
        message = "Checking the live price..."
        ns.Buy.Check(deal, kind, function(check)
            message = check.ok and ("Live price %s. Press again to buy."):format(M.Plain(check.buy)) or W.Color(W.RED, check.reason)
        end)
    end
    UI.Dirty()
end
tab.Press = Press

ns.Listen("BOUGHT", function(ok, check)
    if check.kind ~= "suffix" then
        message = ok and W.Color(W.GREEN, ns.status[1]) or W.Color(W.RED, ns.status[1])
    end
end)
ns.Listen("COMMODITY_DONE", function(_, done)
    if done.src == "vendor" or done.src == "disenchant" then
        message = ns.status[1]
    end
end)

local function Name(deal)
    return W.ItemName(deal.itemID, ns.db.suffixNames[deal.suffixID])
end

local function ButtonFor(deal)
    if Ready(deal) then
        return W.Color(W.GREEN, "Buy"), true
    end
    return "Check", ns.Buy.pending == nil and ns.Buy.commodity == nil
end

local function Link(deal)
    return deal.itemKey
end

function tab.Create(left, right)
    local set = ns.set
    W.Text(left, "Min profit per item", 8, 10)
    fields[1] = W.Money(left, 8, 24, function() return set.vendorMinProfit end, function(v) set.vendorMinProfit = v end)
    W.Text(left, "Min disenchant profit", 8, 56)
    fields[2] = W.Money(left, 8, 70, function() return set.disenchantMinProfit end, function(v) set.disenchantMinProfit = v end)
    W.Text(left, "Max price per item", 8, 102)
    fields[3] = W.Money(left, 8, 116, function() return set.vendorMaxPrice end, function(v) set.vendorMaxPrice = v end)
    W.Text(left, "0 follows your purse, up to 1g. The scan runs cheapest first and starts over past the maximum.",
        8, 146, "GameFontDisableSmall", 148)
    W.Text(left, W.Color(W.GOLD, "Session"), 8, 212)
    stats = W.Text(left, "", 8, 228, "GameFontHighlightSmall", 148)
    W.Button(left, "Pause 30s", 8, 408, 72, function()
        if tab.running() then
            ns.Scan.Stop("Paused for 30 seconds")
            pausedUntil = GetTime() + 30
            C_Timer.After(30, function()
                if pausedUntil > 0 and not ns.Scan.Running() and ns.PanelShown() and UI.Current() == tab then
                    pausedUntil = 0
                    tab.start()
                end
            end)
        end
    end, 22)
    W.Button(left, "Clear", 84, 408, 72, function()
        ns.Scan.vendorDeals, ns.Scan.deDeals = {}, {}
        message = ""
        UI.Dirty()
    end, 22)

    local top = W.Panel(right, 0, 0, UI.RIGHT_W, 226)
    vendorTitle = W.Text(top, "", 8, 7, "GameFontNormalSmall")
    vendorList = W.List(top, 2, 22, 608, {
        { "Item", 6, 260, "LEFT", sort = function(d) return ns.Items.DisplayName(d.itemID) end },
        { "Item price", 268, 80, "RIGHT", sort = function(d) return d.buy end },
        { "Vendor pays", 352, 80, "RIGHT", sort = function(d) return d.vendor end },
        { "Profit", 436, 60, "RIGHT", sort = function(d) return d.profit end },
        { "Listed", 498, 48, "RIGHT", sort = function(d) return d.quantity end },
    }, {
        rows = 10, tooltip = Link,
        fill = function(d)
            return { Name(d), M.Coins(d.buy), M.Coins(d.vendor), W.Color(W.GREEN, M.Coins(d.profit)), tostring(d.quantity) }
        end,
        button = { "Check", 552, 48, function(d) Press(d, "vendor") end, ButtonFor },
    })

    local middle = W.Panel(right, 0, 230, UI.RIGHT_W, 130)
    deTitle = W.Text(middle, "", 8, 7, "GameFontNormalSmall")
    deList = W.List(middle, 2, 22, 608, {
        { "Item", 6, 260, "LEFT" }, { "Item price", 268, 80, "RIGHT" }, { "Materials (avg)", 352, 80, "RIGHT" }, { "Profit", 436, 60, "RIGHT" },
    }, {
        rows = 5, tooltip = Link,
        fill = function(d)
            return { Name(d), M.Coins(d.buy), M.Coins(d.value, 2), W.Color(W.GREEN, M.Coins(d.profit, 2)) }
        end,
        button = { "Check", 552, 48, function(d) Press(d, "disenchant") end, ButtonFor },
    })

    local bottom = W.Panel(right, 0, 364, UI.RIGHT_W, 76)
    note = W.Text(bottom, "", 10, 8, "GameFontHighlightSmall", 594, "LEFT", 2)
    craftText = W.Text(bottom, "", 10, 38, "GameFontHighlightSmall", 470, "LEFT", 3)
    W.Button(bottom, "Watch linen", 504, 44, 100, function()
        local craft = ns.Dip.crafts[1]
        UI.tabs.dip.Watch(craft.mat, ns.Dip.Craft(craft).breakeven - 1, { craft = true })
    end)
end

function tab.Refresh()
    for _, field in ipairs(fields) do
        field:Refresh()
    end
    if order and GetTime() - order.at > 30 then
        order = nil
    end
    local deals = ns.Scan.SortedDeals(ns.Scan.vendorDeals, "profit")
    local materials = ns.Scan.SortedDeals(ns.Scan.deDeals, "profit")
    vendorTitle:SetText(("Under vendor price (%d)"):format(#deals))
    deTitle:SetText(("Worth disenchanting (%d)   needs Enchanting, Classic drop rates%s"):format(#materials,
        ns.Market.Lowest(10940) and "" or ", and a Full Scan for material prices"))
    vendorList:SetData(deals)
    deList:SetData(materials)
    note:SetText(message ~= "" and message or "Each deal takes two clicks: Check reads the live price, Buy pays it.")
    local lines = {}
    for _, craft in ipairs(ns.Dip.crafts) do
        local result = ns.Dip.Craft(craft)
        lines[#lines + 1] = ("%s: %d %s + %d %s, a vendor pays %s. Needs Tailoring. Break-even %s each%s"):format(
            W.Color(W.GOLD, craft.name), craft.count, craft.matName, craft.extra, craft.extraName, M.Plain(result.vendor),
            W.Color(W.GREEN, M.Plain(result.breakeven)),
            result.now and (", now %s, so %s a bag."):format(M.Plain(result.now),
                W.Color(result.profit > 0 and W.GREEN or W.RED, M.Plain(result.profit))) or ". Run a full scan for today's cloth price.")
    end
    craftText:SetText(table.concat(lines, "\n"))
    local session = ns.Ledger.Session("vendor")
    stats:SetText(("Deals shown: %d\nBought: %d\nVendor margin: %s"):format(#deals, session.bought, M.Coins(session.margin)))
end

UI.Register(tab)
