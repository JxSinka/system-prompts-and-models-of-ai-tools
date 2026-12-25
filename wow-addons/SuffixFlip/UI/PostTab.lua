-- Lists what was bought, one click per auction.
local _, ns = ...

local W, M, UI = ns.W, ns.Math, ns.UI

local tab = { id = "post", label = "Post", width = 46, startText = "Rescan Bags" }
local card, list, title, fields = {}, nil, nil, {}
local message = ""

-- Bags only make sense next to a current auction list: without it a listed copy looks unsold.
tab.start = function()
    tab.fresh = true
    ns.Ledger.QueryOwned(true, function(ok)
        if not ok and tab.fresh then
            tab.fresh = false
            message = "Couldn't read your auctions. Press Rescan Bags."
            ns.Sell.ScanBags()
        end
    end)
end

local SOURCES = { suffix = "Suffix", dip = "Dip Watch", vendor = "Vendor", disenchant = "Disenchant", other = "Other", self = "Yourself" }
local HOURS = { "2h", "8h", "24h" }

function tab.enter()
    message = ""
    if ns.Scan.Running() then
        ns.Scan.Stop()
    end
    ns.Dip.Stop()
    ns.SetStatus("Ready", "")
    tab.start()
end

ns.Listen("OWNED", function()
    if tab.fresh and UI.Current() == tab and ns.Ledger.loaded then
        tab.fresh = false
        ns.Sell.ScanBags()
    end
end)

local function Press()
    W.Commit()
    local row = ns.Sell.pending and ns.Sell.pending.row or ns.Sell.Next()
    if row then
        local ok, reason = ns.Sell.Post(row)
        message = ok and "" or W.Color(W.RED, reason)
    end
    UI.Dirty()
end
tab.Press = Press

function tab.Create(left, right)
    local set = ns.set
    local function Repriced(key)
        return function(value)
            set[key] = value
            for _, row in ipairs(ns.Sell.rows) do
                ns.Sell.Reprice(row)
            end
            UI.Dirty()
        end
    end
    local hours = { { 1, "2h" }, { 2, "8h" }, { 3, "24h" } }
    W.Text(left, "Gear listing", 8, 10)
    fields[1] = W.Choice(left, 8, 24, 148, hours, function() return set.gearDuration end, Repriced("gearDuration"))
    W.Text(left, "Shorten if undercutting", 8, 50)
    fields[2] = W.Choice(left, 8, 64, 148, { { 0, "Same" }, { 1, "-1" }, { 2, "-2" } }, function() return set.shorten end, Repriced("shorten"))
    W.Text(left, "Dip Watch listing", 8, 90)
    fields[3] = W.Choice(left, 8, 104, 148, hours, function() return set.dipDuration end, Repriced("dipDuration"))
    W.Text(left, "Dip Watch price sells within", 8, 130)
    fields[4] = W.Choice(left, 8, 144, 98, { { 1, "1h" }, { 24, "24h" } }, function() return set.dipPriceHours end, Repriced("dipPriceHours"))
    W.Text(left, "Gear min price", 8, 174)
    fields[5] = W.Money(left, 8, 188, function() return set.gearMinPrice end, Repriced("gearMinPrice"))
    W.Text(left, W.Color(W.GOLD, "Show buys from"), 8, 220)
    for index, source in ipairs({ "dip", "suffix", "vendor", "disenchant", "other" }) do
        fields[5 + index] = W.Check(left, SOURCES[source], 5, 216 + index * 20, function() return set.showFrom[source] end, function(value)
            set.showFrom[source] = value
            ns.Sell.ScanBags()
        end, source == "other" and "Things SuffixFlip did not buy, like your own drops. They stay unticked until you tick them." or nil)
    end
    W.Text(left, "Gear goes 1c under a cheaper copy while your required profit holds. Otherwise it stays in your bags.",
        8, 350, "GameFontDisableSmall", 148)

    local top = W.Panel(right, 0, 0, UI.RIGHT_W, 116)
    W.Text(top, "Next post", 10, 8, "GameFontDisableSmall")
    top:EnableMouseWheel(true)
    top:SetScript("OnMouseWheel", UI.Wheel(Press))
    card.name = W.Text(top, "", 10, 22, "GameFontNormalLarge", 594, "LEFT", 1)
    for index, label in ipairs({ "Post at", "Cost", "Profit after cut" }) do
        W.Text(top, label, ({ 10, 140, 270 })[index], 46, "GameFontDisableSmall")
    end
    card.depositLabel = W.Text(top, "", 450, 46, "GameFontDisableSmall")
    card.price = W.Text(top, "", 10, 60, "GameFontHighlight", 126, "LEFT", 1)
    card.cost = W.Text(top, "", 140, 60, "GameFontHighlight", 126, "LEFT", 1)
    card.profit = W.Text(top, "", 270, 60, "GameFontHighlight", 176, "LEFT", 1)
    card.deposit = W.Text(top, "", 450, 60, "GameFontHighlight", 150, "LEFT", 1)
    card.note = W.Text(top, "", 10, 84, "GameFontHighlightSmall", 420, "LEFT", 2)
    card.press = W.Button(top, "Post", 440, 86, 80, Press, 22)
    card.skip = W.Button(top, "Skip", 524, 86, 80, function()
        local row = ns.Sell.Next()
        if ns.Sell.pending then
            ns.Sell.Forget()
        elseif row then
            row.skipped = true
            UI.Dirty()
        end
    end, 22)

    local bottom = W.Panel(right, 0, 120, UI.RIGHT_W, 320)
    title = W.Text(bottom, "", 8, 7, "GameFontNormalSmall")
    list = W.List(bottom, 2, 22, 608, {
        { "Item", 24, 196, "LEFT" }, { "Bought for", 222, 62, "LEFT" }, { "Qty", 282, 34, "RIGHT" }, { "Cost", 318, 66, "RIGHT" },
        { "Post at", 386, 66, "RIGHT" }, { "Why", 460, 140, "LEFT" },
    }, {
        rows = 15,
        tooltip = function(row) return row.link end,
        explain = function(row) return { row.why } end,
        check = { function(row)
            return row.queued and not row.posted and not row.skipped, not row.posted and row.price ~= nil and not row.waiting
        end, function(row, value)
            -- Ticking a held item posts it anyway at the price shown.
            row.queued, row.userQueued, row.skipped = value, value, nil
            UI.Dirty()
        end, 2 },
        fill = function(row)
            return {
                W.ItemName(row.itemID, row.suffix), SOURCES[row.src], tostring(row.qty), row.cost and M.Coins(row.cost, 2) or "-",
                row.posted and W.Color(W.GREEN, "posted") or row.waiting and "..." or row.price and M.Coins(row.price, 2) or "-",
                W.Color(row.hold and W.RED or W.GREY, row.why or ""),
            }
        end,
    })
end

function tab.Refresh()
    for _, field in ipairs(fields) do
        field:Refresh()
    end
    local queued, waiting = 0, 0
    for _, row in ipairs(ns.Sell.rows) do
        if row.waiting then
            waiting = waiting + 1
        elseif row.queued and not row.posted and not row.skipped then
            queued = queued + 1
        end
    end
    title:SetText(tab.fresh and "Reading your auctions..."
        or ("In bags (%d)   %d queued%s"):format(#ns.Sell.rows, queued, waiting > 0 and ", pricing " .. waiting .. " more" or ""))
    list:SetData(ns.Sell.rows)
    local pending = ns.Sell.pending
    local row = pending and pending.row or ns.Sell.Next()
    if row then
        local quantity = row.commodity and row.qty or 1
        local price = pending and pending.unit or row.price
        card.name:SetText(W.ItemName(row.itemID, row.suffix) .. (quantity > 1 and W.Color(W.GREY, "  x" .. quantity) or ""))
        card.price:SetText(M.Coins(price) .. (quantity > 1 and " each" or ""))
        card.cost:SetText(row.cost and M.Coins(row.cost) .. (quantity > 1 and " each" or "") or "unknown")
        if row.cost then
            local profit = M.Net(price * quantity) - row.cost * quantity
            card.profit:SetText(W.Color(profit > 0 and W.GREEN or W.RED, ("%s (%+d%%)"):format(M.Coins(profit, nil, true),
                profit / math.max(1, row.cost * quantity) * 100)))
        else
            card.profit:SetText("-")
        end
        local location = ns.Sell.Location(row)
        local duration, deposit
        if location then
            duration, deposit = ns.Sell.Afford(row, location, quantity)
        end
        card.depositLabel:SetText("Deposit " .. (HOURS[duration or row.duration or 0] or ""))
        card.deposit:SetText(deposit and M.Coins(deposit) or "-")
        card.press:SetText(pending and pending.needsConfirm and W.Color(W.GREEN, "Confirm") or "Post")
        card.press:SetEnabled(not pending or pending.needsConfirm == true)
        card.skip:SetEnabled(not pending or pending.needsConfirm == true)
        local short = duration and row.duration and duration < row.duration and W.Color(W.GOLD, ", shorter to afford the deposit") or ""
        card.note:SetText(message ~= "" and message or (row.why or "") .. short)
    else
        card.name:SetText(W.Color(W.GREY, "Nothing queued to post."))
        for _, key in ipairs({ "price", "cost", "profit", "deposit", "depositLabel" }) do
            card[key]:SetText("")
        end
        card.press:SetText("Post")
        card.press:SetEnabled(false)
        card.skip:SetEnabled(false)
        card.note:SetText(message)
    end
end

UI.Register(tab)
