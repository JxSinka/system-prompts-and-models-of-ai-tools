-- Two tabs: your listings, with a verdict on each undercut, and the suffix multiplier table.
local _, ns = ...

local W, M, S, UI = ns.W, ns.Math, ns.Suffix, ns.UI

local tab = { id = "cancel", label = "Cancel", width = 54, startText = "Check Listings" }
local list, title, note, cancelButton, summary
local fields = {}
local message = ""

tab.start = function() ns.Ledger.QueryOwned(true) tab.fresh = true end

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
    if tab.fresh and UI.Current() == tab then
        tab.fresh = false
        ns.Sell.ScanOwned()
    end
end)

local function Press(row)
    row = row or ns.Sell.NextCancel()
    if row then
        local ok, reason = ns.Sell.Cancel(row)
        message = ok and "" or W.Color(W.RED, reason)
    end
    UI.Dirty()
end
tab.Press = Press

function tab.Create(left, right)
    W.Text(left, W.Color(W.GOLD, "When to cancel"), 8, 10)
    local set = ns.set
    fields[1] = W.Check(left, "Tied, theirs newer", 5, 26, function() return set.cancelTied end, function(value)
        set.cancelTied = value
        ns.Sell.RejudgeOwned()
    end)
    W.Text(left, "Ignore under", 8, 56)
    fields[2] = W.Number(left, 104, 51, 36, function() return set.cancelIgnorePct end, function(value)
        set.cancelIgnorePct = value
        ns.Sell.RejudgeOwned()
    end, 0, 100)
    W.Text(left, "%", 144, 56)
    W.Text(left, "Cancelling loses the deposit. An undercut is only chased when 1c under the new copy still makes the "
        .. "profit you set on the Suffix tab, the deposit is under 2% of the price, and you haven't cancelled that name today."
        .. "\n\nCopies far below you are marked too: buying them is often better.",
        8, 84, "GameFontDisableSmall", 148)
    summary = W.Text(left, "", 8, 226, "GameFontHighlightSmall", 148)

    local top = W.Panel(right, 0, 0, UI.RIGHT_W, 44)
    note = W.Text(top, "", 10, 10, "GameFontHighlightSmall", 440, "LEFT", 2)
    cancelButton = W.Button(top, "Cancel Next", 494, 11, 110, function() Press() end, 22)

    local bottom = W.Panel(right, 0, 48, UI.RIGHT_W, 392)
    title = W.Text(bottom, "", 8, 7, "GameFontNormalSmall")
    list = W.List(bottom, 2, 22, 608, {
        { "Item", 6, 190, "LEFT", sort = function(r) return ns.Items.DisplayName(r.itemID, r.suffix) end },
        { "Your price", 198, 72, "RIGHT", sort = function(r) return r.price end },
        { "Lowest", 272, 72, "RIGHT", sort = function(r) return r.lowest or 0 end },
        { "Left", 346, 34, "RIGHT", sort = function(r) return r.timeLeft or 0 end },
        { "Why", 388, 150, "LEFT" },
    }, {
        rows = 19,
        explain = function(row) return { row.why } end,
        tooltip = function(row) return "item:" .. row.itemID end,
        fill = function(row)
            local undercut = row.lowest and row.lowest < row.price
            return {
                W.ItemName(row.itemID, row.suffix) .. (row.quantity > 1 and W.Color(W.GREY, " x" .. row.quantity) or ""),
                M.Coins(row.price, 2), row.lowest and W.Color(undercut and W.RED or W.GREEN, M.Plain(row.lowest)) or "-",
                row.timeLeft and M.Ago(row.timeLeft) or "",
                row.waiting and "checking..." or W.Color(row.advice == "cancel" and W.GOLD or W.GREY, row.why or ""),
            }
        end,
        button = { "Cancel", 544, 56, Press, function(row)
            return row.cancelled == "done" and "Done" or "Cancel", not row.cancelled and not row.waiting and ns.Sell.cancelling == nil
        end },
    })
end

function tab.Refresh()
    for _, field in ipairs(fields) do
        field:Refresh()
    end
    local rows = ns.Sell.cancelRows
    local worth, total = 0, 0
    for _, row in ipairs(rows) do
        total = total + row.price * row.quantity
        if row.advice == "cancel" and not row.cancelled then
            worth = worth + 1
        end
    end
    title:SetText(("Your auctions (%d)"):format(#rows))
    list:SetData(rows)
    local advice = worth > 0 and ("%d undercut and still worth reposting."):format(worth)
    note:SetText(message ~= "" and message or advice or #rows == 0 and "You have no auctions up." or "Nothing worth cancelling.")
    cancelButton:SetEnabled(worth > 0 and ns.Sell.cancelling == nil)
    local ledger = ns.Ledger.Summary()
    summary:SetText(("Listed: %s\nStill unsold: %d items\nTheir cost: %s"):format(M.Coins(total, 2), ledger.open, M.Coins(ledger.openCost, 2)))
end

UI.Register(tab)

--------------------------------------------------------------------------------------------------

local names = { id = "names", label = "Names", width = 52 }
local grid, counter
local GROUPS = { "Cloth", "Leather", "Mail", "Plate", "Cloak", "Jewelry", "Weapon" }

local function Rows()
    local seen, rows = {}, {}
    local function Add(suffixName)
        if seen[suffixName] then
            return
        end
        seen[suffixName] = true
        local row = { key = suffixName, best = 0 }
        for _, group in ipairs(GROUPS) do
            local value, seed, entry = S.Multiplier(ns.market.mult, group, suffixName)
            if value then
                row[group] = { value = value, seed = seed, n = entry and entry.n or 0 }
                row.best = math.max(row.best, value)
            end
        end
        if row.best > 0 then
            rows[#rows + 1] = row
        end
    end
    for suffixName in pairs(S.seeds) do
        Add(suffixName)
    end
    for id in pairs(ns.market.mult) do
        Add(id:match("|(.*)$"))
    end
    table.sort(rows, function(a, b)
        if a.best ~= b.best then
            return a.best > b.best
        end
        return a.key < b.key
    end)
    return rows
end
names.Rows = Rows

function names.Create(left, right)
    W.Text(left, W.Color(W.GOLD, "What a name is worth"), 8, 10)
    W.Text(left, "Each number multiplies the usual price of an item's other suffixes. Of Shadow Wrath at 10.5 means a cloth "
        .. "piece whose other names go for 1g is worth about 10g with it.\n\nGrey comes from the video's December 2026 table (Weapon is one wand). "
        .. "Green has been learned from your own scans; hover a row to see from how many items.", 8, 28, "GameFontDisableSmall", 148)
    counter = W.Text(left, "", 8, 220, "GameFontHighlightSmall", 148)
    local panel = W.Panel(right, 0, 0, UI.RIGHT_W, UI.HEIGHT)
    local columns = { { "Suffix", 8, 150, "LEFT", sort = function(r) return r.key end } }
    for index, group in ipairs(GROUPS) do
        columns[index + 1] = { group, 160 + (index - 1) * 62, 56, "RIGHT", sort = function(r) return r[group] and r[group].value or 0 end }
    end
    grid = W.List(panel, 2, 8, 608, columns, {
        rows = 23,
        fill = function(row)
            local cells = { row.key }
            for index, group in ipairs(GROUPS) do
                local cell = row[group]
                cells[index + 1] = cell and W.Color(cell.n > 0 and W.GREEN or W.GREY, ("%.1f"):format(cell.value)) or ""
            end
            return cells
        end,
        explain = function(row)
            local lines = {}
            for _, group in ipairs(GROUPS) do
                local cell = row[group]
                if cell then
                    local seed = cell.seed and (", video said %.1f"):format(cell.seed) or ""
                    lines[#lines + 1] = ("%s: %.2f from %d items%s"):format(group, cell.value, cell.n, seed)
                end
            end
            return lines
        end,
    })
end

function names.Refresh()
    grid:SetData(Rows())
    local sales, keys, followed = 0, 0, 0
    for _ in pairs(ns.market.snap) do
        followed = followed + 1
    end
    for _, entries in pairs(ns.market.sales) do
        sales = sales + #entries
        keys = keys + 1
    end
    counter:SetText(("Sales recorded: %d\nAcross names: %d\nItems followed: %d"):format(sales, keys, followed))
end

UI.Register(names)
