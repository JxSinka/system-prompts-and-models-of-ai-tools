-- Dip Watch: buy a third of a commodity's cheap stock, relist it behind the wall.
local _, ns = ...

local W, M, UI = ns.W, ns.Math, ns.UI

local tab = { id = "dip", label = "Dip Watch", width = 72, startText = "Start Watch", stopText = "Stop Watch" }
local slotFrames, fields, text, bars, chart = {}, {}, {}, {}, nil
local itemBox, buyButton, baitButton, stats
local selected = 1
local message = ""
local bait = 0
local anyway = 0 -- until then, another press buys against the profit check
local BARS = 44

tab.start = function()
    if ns.Scan.Running() then
        ns.Scan.Stop()
    end
    ns.Dip.Start()
end
tab.stop = function() ns.Dip.Stop() end
tab.running = function() return ns.Dip.Running() end

function tab.Select(index)
    W.Commit() -- a price still being typed belongs to the slot it was typed for
    selected = index
    message = ""
    local slot = ns.Dip.Slot(index)
    itemBox:SetText(slot and tostring(slot.itemID) or "")
    UI.Dirty()
end

-- Accepts an item ID or a pasted link.
local function Assign(value)
    local itemID = tonumber(value) or tonumber(value:match("item:(%d+)"))
    local slot = ns.Dip.Slot(selected)
    if not itemID and value ~= "" then
        local wanted = value:lower()
        for id, item in pairs(ns.db.items) do
            if item.n:lower() == wanted then
                itemID = id
                break
            end
        end
        if not itemID then
            message = W.Color(W.RED, ("No scan has seen \"%s\" yet. Use its item ID, or shift-click the item here."):format(value))
        end
    end
    if itemID and (not slot or slot.itemID ~= itemID) then
        local usual = ns.Market.Usual(itemID)
        message = ""
        ns.Dip.SetSlot(selected, itemID, usual and M.MaxBuy(usual, ns.set.dipMargin) or 0)
    elseif value == "" and slot then
        ns.Dip.SetSlot(selected, nil)
    end
    UI.Dirty()
end
tab.Assign = Assign

-- Used by the side panel's Watch buttons.
function tab.Watch(itemID, maxPrice, how)
    W.Commit()
    local free
    for index = 1, ns.Dip.SLOTS do
        local slot = ns.Dip.Slot(index)
        if slot and slot.itemID == itemID then
            free = index
            break
        end
        free = free or not slot and index or nil
    end
    free = free or selected
    ns.Dip.SetSlot(free, itemID, maxPrice, how)
    selected = free
    UI.Select("dip")
    tab.Select(free)
    if not ns.Dip.Running() then
        tab.start()
    end
end

local function SlotValue(key)
    return function()
        local slot = ns.Dip.Slot(selected)
        return slot and slot[key] or 0
    end, function(value)
        local slot = ns.Dip.Slot(selected)
        if slot then
            slot[key] = value
            if key == "need" then
                slot.done = nil
            end
            UI.Dirty()
        end
    end
end

-- The bait is one unit posted low, so undercutters follow it down.
local function BaitRow()
    local slot = ns.Dip.Slot(selected)
    if not slot then
        return nil
    end
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for index = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, index)
            if info and info.itemID == slot.itemID and not info.isLocked and not info.isBound then
                return { bag = bag, slot = index, itemID = info.itemID, link = info.hyperlink, commodity = true, qty = info.stackCount,
                    key = ns.Suffix.Key(info.itemID, ""), suffix = "", duration = 1 }
            end
        end
    end
end

local function Bar(index)
    if not bars[index] then
        local bar = chart:CreateTexture(nil, "ARTWORK")
        local label = chart:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        bars[index] = { bar = bar, label = label }
    end
    return bars[index]
end

local CHART_W, CHART_H = 588, 78

local function DrawChart(plan)
    for _, entry in ipairs(bars) do
        entry.bar:Hide()
        entry.label:Hide()
    end
    for _, marker in ipairs({ chart.buy, chart.usual, chart.wall }) do
        marker:Hide()
        marker.text:Hide()
    end
    local tiers = plan and plan.data and plan.data.tiers
    if not tiers or #tiers == 0 then
        return
    end
    local count = math.min(BARS, #tiers)
    local tallest = 1
    for index = 1, count do
        tallest = math.max(tallest, tiers[index].qty)
    end
    local step = CHART_W / count
    local labelEvery = math.max(1, math.ceil(46 / step))
    local wallPrice = plan.wall and plan.wall.price
    for index = 1, count do
        local tier, entry = tiers[index], Bar(index)
        local x = (index - 1) * step
        entry.bar:ClearAllPoints()
        entry.bar:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x + 1, 14)
        -- Square root keeps small piles visible beside a wall of thousands.
        entry.bar:SetSize(math.max(2, math.min(step - 2, 26)), math.max(2, math.sqrt(tier.qty / tallest) * (CHART_H - 50)))
        if tier.price <= plan.slot.max then
            entry.bar:SetColorTexture(0.35, 0.95, 0.4, 0.9)
        elseif tier.price == wallPrice then
            entry.bar:SetColorTexture(1, 0.82, 0, 0.95)
        else
            entry.bar:SetColorTexture(0.5, 0.5, 0.5, 0.8)
        end
        entry.bar:Show()
        if (index - 1) % labelEvery == 0 then
            entry.label:ClearAllPoints()
            entry.label:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x, 0)
            entry.label:SetText(M.Plain(tier.price))
            entry.label:Show()
        end
    end
    -- Each marker stands before the first bar at or past its price.
    local function Mark(marker, price, label, row, after)
        if not price or price <= 0 then
            return
        end
        local at = count
        for index = 1, count do
            if tiers[index].price > price or not after and tiers[index].price == price then
                at = index - 1
                break
            end
        end
        if at >= count then
            return
        end
        local x = at * step
        marker:ClearAllPoints()
        marker:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x, 14)
        marker:Show()
        marker.text:ClearAllPoints()
        if x > CHART_W - 110 then
            marker.text:SetPoint("TOPRIGHT", chart, "TOPLEFT", x - 3, -row)
        else
            marker.text:SetPoint("TOPLEFT", chart, "TOPLEFT", x + 3, -row)
        end
        marker.text:SetText(label .. " " .. M.Plain(price))
        marker.text:Show()
    end
    Mark(chart.buy, plan.slot.max, "Max", 0, true)
    Mark(chart.usual, plan.usual, plan.usualFrom, 10)
    Mark(chart.wall, wallPrice, "Wall", 20)
end

function tab.Create(left, right)
    local set = ns.set
    text.slotLabel = W.Text(left, "", 8, 10)
    if ChatFrameUtil and ChatFrameUtil.InsertLink then
        hooksecurefunc(ChatFrameUtil, "InsertLink", function(link)
            if link and itemBox:HasFocus() then
                itemBox:SetText(link)
                itemBox:ClearFocus()
            end
        end)
    end
    itemBox = W.EditBox(left, 8, 24, 146, function(self) Assign(self:GetText()) end)
    W.Text(left, "Max price per item", 8, 54)
    local getMax, setMax = SlotValue("max")
    fields[1] = W.Money(left, 8, 68, getMax, setMax)
    W.Text(left, "Buy percentage", 8, 99)
    fields[2] = W.Number(left, 100, 94, 40, function()
        local slot = ns.Dip.Slot(selected)
        return slot and slot.pct or set.dipBuyPct
    end, function(v)
        local slot = ns.Dip.Slot(selected)
        if slot and slot.pct then
            slot.pct = v
        else
            set.dipBuyPct = v
        end
        UI.Dirty()
    end, 1, 100)
    W.Text(left, "%", 144, 99)
    W.Text(left, "Profit after cut", 8, 121)
    fields[3] = W.Number(left, 100, 116, 40, function() return set.dipMargin end, function(v) set.dipMargin = v UI.Dirty() end, 0, 900)
    W.Text(left, "%", 144, 121)
    W.Text(left, "For yourself (units)", 8, 143)
    local getNeed, setNeed = SlotValue("need")
    fields[4] = W.Number(left, 110, 138, 40, getNeed, setNeed)
    W.Text(left, "Keep in purse", 8, 165)
    fields[5] = W.Number(left, 100, 160, 40, function() return set.reservePct end, function(v) set.reservePct = v UI.Changed() end, 0, 90)
    W.Text(left, "%", 144, 165)
    W.Text(left, "Bait price (posts 1 unit)", 8, 194)
    fields[6] = W.Money(left, 8, 208, function() return bait end, function(v) bait = v UI.Dirty() end)
    baitButton = W.Button(left, "Post bait", 8, 234, 148, function()
        W.Commit()
        local pending = ns.Sell.pending
        local row = pending and pending.bait and pending.row or BaitRow()
        local ok, reason = false, "none in your bags"
        if row then
            ok, reason = ns.Sell.Post(row, bait, 1)
            if ns.Sell.pending then
                ns.Sell.pending.bait = true
            end
        end
        message = ok and "Posting one unit..." or W.Color(W.RED, reason)
        UI.Dirty()
    end)
    stats = W.Text(left, "", 8, 268, "GameFontHighlightSmall", 148)
    W.Text(left, "Each press buys a third of the stock under your max. Keep going until it is gone: what stays listed sells before yours.",
        8, 384, "GameFontDisableSmall", 148)

    for index = 1, ns.Dip.SLOTS do
        local frame = W.Panel(right, (index - 1) * 206, 0, 202, 62)
        local click = CreateFrame("Button", nil, frame)
        click:SetAllPoints()
        click:SetScript("OnClick", function() tab.Select(index) end)
        frame.glow = click:CreateTexture(nil, "BACKGROUND")
        frame.glow:SetAllPoints()
        frame.name = W.Text(click, "", 8, 7, "GameFontHighlightSmall", 120, "LEFT", 1)
        frame.state = W.Text(click, "", 108, 7, "GameFontHighlightSmall", 68, "RIGHT", 1)
        frame.line = W.Text(click, "", 8, 24, "GameFontDisableSmall", 186, "LEFT", 1)
        frame.use = W.Text(click, "", 8, 42, "GameFontDisableSmall", 186, "LEFT", 1)
        frame.clear = W.Button(click, "x", 180, 4, 18, function()
            ns.Dip.SetSlot(index, nil)
            if selected == index then
                itemBox:SetText("")
            end
        end, 16)
        slotFrames[index] = frame
    end

    local main = W.Panel(right, 0, 66, UI.RIGHT_W, 296)
    text.name = W.Text(main, "", 10, 9, "GameFontNormalLarge", 400, "LEFT", 1)
    text.checked = W.Text(main, "", 10, 32, "GameFontDisableSmall", 594, "LEFT", 1)
    text.summary = W.Text(main, "", 10, 48, "GameFontHighlight", 594, "LEFT", 2)
    local boxes = { { "Eligible stock", "eligible", 10 }, { "Buy this batch", "batch", 160 },
        { "Price per item (up to)", "top", 310 }, { "Batch total", "total", 460 } }
    for _, box in ipairs(boxes) do
        W.Text(main, box[1], box[3], 86, "GameFontDisableSmall")
        text[box[2]] = W.Text(main, "", box[3], 101, "GameFontNormalLarge", 146, "LEFT", 1)
    end
    W.Text(main, "Stock by price", 10, 130, "GameFontHighlightSmall")
    W.Text(main, "taller = more units", 100, 130, "GameFontDisableSmall")
    text.history = W.Text(main, "", 220, 130, "GameFontDisableSmall", 384, "RIGHT", 1)
    chart = CreateFrame("Frame", nil, main)
    chart:SetPoint("TOPLEFT", 12, -148)
    chart:SetSize(CHART_W, CHART_H + 22)
    CHART_H = CHART_H + 22
    local axis = chart:CreateTexture(nil, "BACKGROUND")
    axis:SetColorTexture(0.6, 0.6, 0.6, 0.6)
    axis:SetPoint("BOTTOMLEFT", 0, 13)
    axis:SetSize(CHART_W, 1)
    for key, color in pairs({ buy = { 0.35, 0.95, 0.4 }, usual = { 0.85, 0.85, 0.85 }, wall = { 1, 0.82, 0 } }) do
        local marker = chart:CreateTexture(nil, "OVERLAY")
        marker:SetColorTexture(color[1], color[2], color[3], 0.9)
        marker:SetSize(1, CHART_H - 14)
        marker.text = chart:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        marker.text:SetTextColor(color[1], color[2], color[3])
        chart[key] = marker
    end
    text.under = W.Text(main, "", 10, 256, "GameFontHighlightSmall", 594, "LEFT", 1)
    text.toWall = W.Text(main, "", 10, 272, "GameFontHighlightSmall", 594, "LEFT", 1)

    local bottom = W.Panel(right, 0, 366, UI.RIGHT_W, 74)
    text.note = W.Text(bottom, "", 10, 8, "GameFontHighlightSmall", 470, "LEFT", 5)
    buyButton = W.Button(bottom, "Buy", 494, 8, 110, function()
        local slot = ns.Dip.Slot(selected)
        local before = slot and slot.max .. ":" .. (slot.need or 0)
        W.Commit()
        if slot and before ~= slot.max .. ":" .. (slot.need or 0) then
            message = "Settings changed. Look at the new numbers and press again."
            UI.Dirty()
            return
        end
        local ok, reason, ask = ns.Dip.Buy(selected, GetTime() < anyway)
        anyway = ask and GetTime() + 10 or 0
        message = ok and "Buying..." or W.Color(W.RED, reason .. (ask and ". Press again to buy anyway." or ""))
        UI.Dirty()
    end, 24)
end

ns.Listen("COMMODITY_DONE", function(_, order)
    if order.src == "dip" or order.src == "self" then
        message = ns.status[1]
    end
end)

local function Note(plan)
    local buy, lines = plan.buy, {}
    if message ~= "" then
        lines[1] = message
    end
    if plan.slot.pct and buy.qty > 0 then
        lines[#lines + 1] = ("Buys %d%% of the cheap pile, to sell under the next one."):format(plan.slot.pct)
    end
    if buy.qty > 0 then
        lines[#lines + 1] = ("Buy %d, leave %d listed. Never over %s each."):format(buy.qty, buy.eligible - buy.qty, M.Plain(plan.slot.max))
    end
    if buy.limited then
        lines[#lines + 1] = ("Your %s covers %d of %d. The other %d, from %s, have to sell before yours."):format(
            plan.capped and "limit for one item" or "gold", buy.qty, buy.want, buy.want - buy.qty, M.Plain(buy.nextPrice))
    end
    if plan.slot.done then
        lines[#lines + 1] = "You have what you wanted. Set a new count, or press x."
    elseif plan.slot.craft then
        lines[#lines + 1] = "For crafting, kept off the Post tab."
    elseif plan.self then
        lines[#lines + 1] = ("For yourself: %d still wanted, kept off the Post tab."):format(plan.slot.need)
    elseif plan.slot.max == 0 then
        lines[#lines + 1] = "Set a max price first."
    elseif plan.profit then
        lines[#lines + 1] = plan.pays and W.Color(W.GREEN, ("Profit check passes%s: about %s after the cut."):format(
            plan.how == "flow" and "" or " if the guess holds", M.Plain(plan.profit)))
            or W.Color(W.RED, ("Profit check: would not pay over %s each, this batch averages %s."):format(M.Plain(plan.payUpTo), M.Plain(plan.average)))
    end
    return table.concat(lines, "\n")
end

function tab.Refresh()
    for _, field in ipairs(fields) do
        field:Refresh()
    end
    text.slotLabel:SetText("Item link or ID  " .. W.Color(W.GOLD, "slot " .. selected))
    for index, frame in ipairs(slotFrames) do
        local slot = ns.Dip.Slot(index)
        local plan = slot and ns.Dip.Plan(index)
        frame.glow:SetColorTexture(plan and plan.state == "IN RANGE" and 0.1 or 0.25, 0.35, 0.15, index == selected and 0.45 or 0)
        frame.clear:SetShown(slot and true or false)
        if plan then
            frame.name:SetText(index .. ". " .. plan.name)
            frame.state:SetText(W.Color(plan.state == "IN RANGE" and W.GREEN or W.GREY, plan.state))
            frame.line:SetText(("max %s   low %s"):format(M.Coins(slot.max), plan.data and plan.data.low and M.Coins(plan.data.low) or "?"))
            frame.use:SetText(slot.craft and "Crafting" or (slot.need or 0) > 0 and "For yourself: " .. slot.need or "Resale")
        else
            frame.name:SetText(index .. ". Empty")
            frame.state:SetText("")
            frame.line:SetText("Type an item or press Watch")
            frame.use:SetText("on a dip in the side panel")
        end
    end

    local plan = ns.Dip.Plan(selected)
    local ready = plan and plan.buy
    text.name:SetText(plan and plan.name or W.Color(W.GREY, "Slot " .. selected .. " is empty"))
    if ready then
        local buy = plan.buy
        text.checked:SetText(("Last stock check %s ago   Searches left this minute: %d"):format(
            M.Ago(math.floor(GetTime() - plan.data.t)), math.max(0, ns.Queue.Budget())))
        local resale = ""
        if plan.resale then
            resale = ("\nPay up to %s, %s at %s%s"):format(M.Coins(plan.payUpTo),
                plan.how == "flow" and "sells in a day" or "guess: resells", M.Coins(plan.resale),
                plan.ahead > 0 and (" with %d ahead"):format(plan.ahead) or "")
        end
        text.summary:SetText(("Lowest now %s   %s   Buying at %s or less%s"):format(
            M.Coins(plan.data.low), plan.usual and plan.usualFrom .. " " .. M.Coins(plan.usual) or "Usual unknown", M.Coins(plan.slot.max), resale))
        text.eligible:SetText(W.Color(W.WHITE, tostring(buy.eligible)))
        text.batch:SetText(W.Color(W.WHITE, tostring(buy.qty)))
        text.top:SetText(buy.qty > 0 and M.Coins(buy.top) or "-")
        text.total:SetText(buy.qty > 0 and M.Coins(buy.total) or "-")
        text.under:SetText(W.Color(W.GREEN, ("Up to %s: %d units, %s"):format(M.Plain(plan.slot.max), buy.eligible, M.Plain(buy.eligibleCost)))
            .. (plan.flow and W.Color(W.GREY, ("    about %d units leave an hour"):format(plan.flow)) or ""))
        text.toWall:SetText(plan.wall and W.Color(W.GOLD, ("From there to the wall at %s: %d units, %s"):format(
            M.Plain(plan.wall.price), plan.wall.units, M.Plain(plan.wall.cost))) or "")
        text.note:SetText(Note(plan))
    else
        for _, key in ipairs({ "checked", "summary", "eligible", "batch", "top", "total", "under", "toWall" }) do
            text[key]:SetText("")
        end
        text.checked:SetText(plan and (tab.running() and "Waiting for the first stock check..." or "Press Start Watch.")
            or "Rough Stone is 2835, Light Feather 17056, Fish Oil 17058.")
        text.note:SetText(message)
    end
    local history = plan and ns.Dip.history[plan.itemID]
    local steps = {}
    for index = math.max(1, history and #history - 5 or 1), history and #history or 0 do
        steps[#steps + 1] = M.Plain(history[index][2])
    end
    text.history:SetText(#steps > 1 and "Lows this session: " .. table.concat(steps, " > ") or "")
    DrawChart(ready and plan or nil)
    buyButton:SetText(ready and plan.buy.qty > 0 and "Buy " .. plan.buy.qty or "Buy")
    buyButton:SetEnabled(ready and plan.buy.qty > 0 and not plan.data.stale and ns.Buy.commodity == nil or false)
    local pending = ns.Sell.pending
    local confirm = pending and pending.bait and pending.needsConfirm
    baitButton:SetText(confirm and W.Color(W.GREEN, "Confirm bait") or "Post bait")
    baitButton:SetEnabled(confirm or bait > 0 and plan ~= nil and pending == nil)
    if not itemBox:HasFocus() then
        local slot = ns.Dip.Slot(selected)
        itemBox:SetText(slot and tostring(slot.itemID) or "")
    end
    local session = ns.Ledger.Session("dip")
    stats:SetText(("Bought: %d\nSpent: %s"):format(session.bought, M.Coins(session.spent)))
end

UI.Register(tab)
