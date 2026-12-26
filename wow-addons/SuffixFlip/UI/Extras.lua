-- Side panel, item tooltips, the merchant button, a price hint on Blizzard's Sell tab, and /sflip.
local _, ns = ...

local W, M, S, UI = ns.W, ns.Math, ns.Suffix, ns.UI

--------------------------------------------------------------------------------------------------
-- Side panel: what the scans turned up outside the current tab

local side = { rows = {} }
local SIDE_ROWS = 6

local function Shorten(text, length)
    return #text > length and text:sub(1, length - 1) .. "." or text
end

local function BuildSide()
    local frame = W.Panel(UI.root, 806, 26, 236, 330)
    side.frame = frame
    side.goodTitle = W.Text(frame, "", 8, 8, "GameFontNormalSmall")
    side.good = W.Text(frame, "", 8, 24, "GameFontHighlightSmall", 220, "LEFT", 4)
    side.deTitle = W.Text(frame, "", 8, 84, "GameFontNormalSmall")
    side.de = W.Text(frame, "", 8, 100, "GameFontHighlightSmall", 220, "LEFT", 3)
    side.dipTitle = W.Text(frame, "", 8, 148, "GameFontNormalSmall")
    side.dipNote = W.Text(frame, "", 8, 166, "GameFontDisableSmall", 220, "LEFT", 3)
    for index = 1, SIDE_ROWS do
        local y = 164 + (index - 1) * 26
        local row = {
            name = W.Text(frame, "", 8, y, "GameFontHighlightSmall", 164, "LEFT", 1),
            line = W.Text(frame, "", 8, y + 12, "GameFontDisableSmall", 164, "LEFT", 1),
        }
        row.button = W.Button(frame, "Watch", 176, y + 2, 52, function()
            if row.dip then
                UI.tabs.dip.Watch(row.dip.itemID, row.dip.max, row.dip.how)
            end
        end)
        side.rows[index] = row
    end
end

local function RefreshSide()
    if not side.frame then
        return
    end
    local ready = UI.tabs.suffix.Split()
    side.goodTitle:SetText(("Good deals now (%d)"):format(#ready))
    local lines = {}
    for index = 1, math.min(4, #ready) do
        local deal = ready[index]
        lines[index] = ("%s %s"):format(Shorten(ns.Items.DisplayName(deal.itemID, deal.suffix), 25), W.Color(W.GREEN, ("+%d%%"):format(deal.pct)))
    end
    side.good:SetText(#lines > 0 and table.concat(lines, "\n") or W.Color(W.GREY, "Nothing at its price yet."))
    local materials = ns.Scan.SortedDeals(ns.Scan.deDeals, "profit")
    side.deTitle:SetText(("Disenchant deals (%d)"):format(#materials))
    lines = {}
    for index = 1, math.min(3, #materials) do
        lines[index] = ("%s +%s"):format(Shorten(ns.Items.DisplayName(materials[index].itemID), 24), M.Coins(materials[index].profit, 1))
    end
    side.de:SetText(#lines > 0 and table.concat(lines, "\n") or W.Color(W.GREY, "None yet."))
    local gaps, nearest, unread = ns.Scan.Gaps()
    local dips = {}
    for _, dip in pairs(ns.Scan.dips) do
        dips[#dips + 1] = dip
    end
    table.sort(dips, function(a, b)
        local left, right = (a.usual - a.now) / a.usual, (b.usual - b.now) / b.usual
        if left ~= right then
            return left > right
        end
        return a.itemID < b.itemID
    end)
    -- Gaps need one full scan; dips need a price history. Gaps go first.
    local list = {}
    for _, gap in ipairs(gaps) do
        list[#list + 1] = { itemID = gap.itemID, max = gap.max, how = { pct = 100 },
            line = ("%s, next %s, %+d%% on %d"):format(M.Plain(gap.max), M.Plain(gap.next), gap.pct, gap.units) }
    end
    for _, dip in ipairs(dips) do
        list[#list + 1] = { itemID = dip.itemID, max = dip.max, line = ("now %s, usual %s"):format(M.Plain(dip.now), M.Plain(dip.usual)) }
    end
    side.dipTitle:SetText(("Commodity gaps and dips (%d)"):format(#list))
    local note = "Run a Full Scan to find stock priced well under the next pile."
    if unread > 0 then
        note = ("Reading price ladders, %d left."):format(unread)
    elseif nearest then
        note = ("Nothing clears %d%% yet. Nearest: %s, %+d%%."):format(ns.set.dipMargin, ns.Items.DisplayName(nearest.itemID), nearest.pct)
    end
    side.dipNote:SetText(#list == 0 and note or "")
    for index, row in ipairs(side.rows) do
        local dip = list[index]
        row.dip = dip
        row.name:SetText(dip and ns.Items.DisplayName(dip.itemID) or "")
        row.line:SetText(dip and dip.line or "")
        row.button:SetShown(dip ~= nil)
    end
end

ns.Listen("UI_BUILT", BuildSide)
ns.Listen("UI_REFRESH", RefreshSide)

--------------------------------------------------------------------------------------------------
-- Tooltips

local function TooltipLines(tooltip, link)
    if not ns.set or not ns.set.tooltip or not link then
        return
    end
    local suffixName, itemID = ns.Items.SuffixFromLink(link)
    if not suffixName or suffixName == "" then
        return
    end
    local value = ns.Market.Value(itemID, suffixName)
    local entry = ns.Market.Entry(itemID, suffixName)
    if value then
        local source = value.src == "est" and "estimate" or value.src == "tsm" and "TSM" or value.count .. " sales"
        tooltip:AddDoubleLine("SuffixFlip value", M.Coins(value.price) .. W.Color(W.GREY, " (" .. source .. ")"), 1, 0.82, 0, 1, 1, 1)
    end
    if entry and entry.p and entry.q > 0 then
        tooltip:AddDoubleLine("Lowest listed", M.Coins(entry.p) .. W.Color(W.GREY, " " .. M.Ago(ns.Now() - entry.t) .. " ago"), 1, 0.82, 0, 1, 1, 1)
    end
end

ns.Listen("LOADED", function()
    if TooltipDataProcessor and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
            if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip or not tooltip.GetItem then
                return
            end
            -- A tooltip must never break because of a price line.
            pcall(function()
                local _, link = tooltip:GetItem()
                TooltipLines(tooltip, link)
            end)
        end)
    end
end)

--------------------------------------------------------------------------------------------------
-- Merchant

local merchant

local function RefreshMerchant()
    if not merchant or not merchant:IsShown() then
        return
    end
    local items, total = ns.Sell.VendorItems()
    merchant.text:SetText(#items > 0 and ("%d vendor buys\nworth %s"):format(#items, M.Coins(total)) or "No vendor buys left")
    merchant.button:SetEnabled(#items > 0)
end

ns.On("MERCHANT_SHOW", function()
    if not ns.market or not MerchantFrame then
        return
    end
    if #ns.Sell.VendorItems() == 0 then
        return
    end
    if not merchant then
        merchant = W.Panel(MerchantFrame, 0, 0, 150, 84)
        merchant:ClearAllPoints()
        merchant:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 4, -24)
        W.Text(merchant, W.Color(W.GOLD, "SuffixFlip"), 8, 8)
        merchant.text = W.Text(merchant, "", 8, 24, "GameFontHighlightSmall", 136, "LEFT", 2)
        merchant.button = W.Button(merchant, "Sell vendor buys", 8, 54, 134, function()
            local sold, left = ns.Sell.SellToVendor()
            ns.Print("Sold %d stacks%s.", sold, left > 0 and ", click again for " .. left .. " more" or "")
            C_Timer.After(0.5, RefreshMerchant)
        end)
    end
    merchant:Show()
    RefreshMerchant()
end)

ns.On("MERCHANT_CLOSED", function()
    if merchant then
        merchant:Hide()
    end
end)

--------------------------------------------------------------------------------------------------
-- A suggested price on Blizzard's own Sell tab

local hint

local function RefreshHint()
    local sell = AuctionHouseFrame and AuctionHouseFrame.ItemSellFrame
    if not hint or not sell then
        return
    end
    local location = sell:GetItem()
    local link = location and C_Item.DoesItemExist(location) and C_Item.GetItemLink(location)
    local suffixName, itemID = ns.Items.SuffixFromLink(link)
    local value = suffixName and suffixName ~= "" and ns.Market.Value(itemID, suffixName)
    hint:SetShown(value and true or false)
    if value then
        hint.price = value.price
        hint.text:SetText(("%s %s\n%s"):format(W.Color(W.GOLD, "Suffix price:"), M.Coins(value.price),
            W.Color(W.GREY, value.src == "est" and "estimated from other suffixes" or ("from %d sales of this item + suffix"):format(value.count))))
    end
end

ns.Listen("UI_BUILT", function()
    local sell = AuctionHouseFrame.ItemSellFrame
    if not sell or not sell.GetItem or not sell.SetItem or not sell.PriceInput or not sell.PostButton then
        return
    end
    hint = W.Panel(sell, 0, 0, 300, 40)
    hint:ClearAllPoints()
    hint:SetPoint("BOTTOM", sell, "BOTTOM", 0, 50) -- above Blizzard's buyout checkbox
    hint.text = W.Text(hint, "", 8, 7, "GameFontHighlightSmall", 206, "LEFT", 2)
    W.Button(hint, "Use price", 220, 9, 74, function()
        if hint.price then
            sell.PriceInput:SetAmount(hint.price)
        end
    end)
    hint:Hide()
    hooksecurefunc(sell, "SetItem", RefreshHint)
end)

--------------------------------------------------------------------------------------------------
-- Slash command

local function Stats()
    local summary = ns.Ledger.Summary()
    local ids = {}
    for id in pairs(summary.days) do
        ids[#ids + 1] = id
    end
    table.sort(ids)
    local total = 0
    for index, id in ipairs(ids) do
        local day = summary.days[id]
        total = total + (day.profit or 0)
        if index > #ids - 10 then
            ns.Print("%s: spent %s, sold %s, profit %s", id, M.Plain(day.spent), M.Plain(day.sold), M.Plain(day.profit or 0))
        end
    end
    ns.Print("Total profit %s. %d items still unsold, cost %s.", M.Plain(total), summary.open, M.Plain(summary.openCost))
end

-- Lists anything this client lacks, so a broken feature can be named instead of guessed at.
function UI.SelfCheck()
    local missing = {}
    for _, name in ipairs({
        "SendBrowseQuery", "RequestMoreBrowseResults", "GetBrowseResults", "HasFullBrowseResults", "SendSearchQuery",
        "SendSellSearchQuery", "GetNumItemSearchResults", "GetItemSearchResultInfo", "HasFullItemSearchResults", "MakeItemKey",
        "GetItemKeyInfo", "PlaceBid", "GetNumCommoditySearchResults", "GetCommoditySearchResultInfo", "StartCommoditiesPurchase",
        "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase", "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity",
        "CalculateItemDeposit", "CalculateCommodityDeposit", "QueryOwnedAuctions", "GetOwnedAuctions", "CancelAuction", "CanCancelAuction",
        "GetCancelCost", "HasFullOwnedAuctionResults", "SupportsCopperValues", "IsSellItemValid", "GetItemCommodityStatus", "IsThrottledMessageSystemReady",
    }) do
        if type(C_AuctionHouse[name]) ~= "function" then
            missing[#missing + 1] = "C_AuctionHouse." .. name
        end
    end
    for _, name in ipairs({ "UncommonQuality", "RareQuality" }) do
        if not Enum.AuctionHouseFilter[name] then
            missing[#missing + 1] = "Enum.AuctionHouseFilter." .. name
        end
    end
    if ns.Scan.unnamed > 0 then
        missing[#missing + 1] = ("the names of %d auction rows this session, which stay off the lists"):format(ns.Scan.unnamed)
    end
    for _, event in ipairs(ns.missingEvents or {}) do
        missing[#missing + 1] = "event " .. event
    end
    return missing
end

SLASH_SUFFIXFLIP1 = "/sflip"
SLASH_SUFFIXFLIP2 = "/suffixflip"
SlashCmdList.SUFFIXFLIP = function(input)
    local command, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = command:lower()
    if command == "stats" then
        Stats()
    elseif command == "check" then
        local missing = UI.SelfCheck()
        local version, build, _, interface = GetBuildInfo()
        ns.Print("Client %s.%s, interface %s. Market %s.", version, build, tostring(interface), ns.marketID)
        ns.Print(#missing == 0 and "Every function it needs exists." or "Missing: " .. table.concat(missing, ", "))
        if ns.lastError then
            ns.Print("Last error: %s", ns.lastError)
        end
    elseif command == "goal" and tonumber(rest) then
        ns.set.goal = math.max(1, math.floor(tonumber(rest) * 10000))
        ns.Print("Goal set to %s.", M.Plain(ns.set.goal))
        UI.Dirty()
    elseif command == "tooltip" then
        ns.set.tooltip = not ns.set.tooltip
        ns.Print("Tooltip prices %s.", ns.set.tooltip and "on" or "off")
    elseif command == "thread" and tonumber(rest) then
        ns.set.threadCost = math.floor(tonumber(rest))
        ns.Print("Coarse Thread costs %s.", M.Plain(ns.set.threadCost))
        UI.Dirty()
    elseif command == "market" and rest ~= "" then
        ns.UseMarket(rest, true)
        ns.Market.Rebuild()
        ns.Scan.RefreshDeals()
        ns.Print("Prices now come from market %s.", rest)
    elseif command == "value" and rest ~= "" then
        local suffixName, itemID = ns.Items.SuffixFromLink(rest)
        local value = itemID and ns.Market.Value(itemID, suffixName)
        ns.Print(value and ("%s: %s (%s, %d sales)"):format(rest, M.Plain(value.price), value.src, value.count) or "No price known for that yet.")
    elseif command == "forget" and rest ~= "" then
        local suffixName, itemID = ns.Items.SuffixFromLink(rest)
        if itemID then
            ns.Print("%s no longer counts as held (%d units).", rest, ns.Ledger.Forget(S.Key(itemID, suffixName)))
        end
    elseif command == "reset" and rest == "sales" then
        ns.market.sales, ns.market.snap = {}, {}
        ns.Print("Forgot every recorded sale.")
    elseif command == "" and UI.Open and ns.atAuctionHouse then
        UI.Open()
    else
        ns.Print("Open the auction house and click the SuffixFlip tab.")
        ns.Print("/sflip stats, check, value [link], forget [link], goal <gold>, thread <copper>, tooltip, market <name>, reset sales")
    end
end
ns.Stats = Stats
