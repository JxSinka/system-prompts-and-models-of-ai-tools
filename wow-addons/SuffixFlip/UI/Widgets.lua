-- Small building blocks shared by every tab.
local _, ns = ...

local W = {}
ns.W = W

local M = ns.Math

W.GOLD, W.GREY, W.RED, W.GREEN, W.WHITE = "|cffffd100", "|cff9d9d9d", "|cffff5555", "|cff55ff55", "|cffffffff"

function W.Color(code, text)
    return code .. text .. "|r"
end

local function Line(frame, from, to, horizontal)
    local line = frame:CreateTexture(nil, "BORDER")
    line:SetColorTexture(0.38, 0.36, 0.32, 1)
    line:SetPoint(from)
    line:SetPoint(to)
    if horizontal then
        line:SetHeight(1)
    else
        line:SetWidth(1)
    end
end

function W.Panel(parent, x, y, width, height)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", x, -y)
    frame:SetSize(width, height)
    local back = frame:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0.04, 0.04, 0.05, 0.92)
    Line(frame, "TOPLEFT", "TOPRIGHT", true)
    Line(frame, "BOTTOMLEFT", "BOTTOMRIGHT", true)
    Line(frame, "TOPLEFT", "BOTTOMLEFT", false)
    Line(frame, "TOPRIGHT", "BOTTOMRIGHT", false)
    return frame
end

-- A width makes the text wrap; `lines` caps how far.
function W.Text(parent, text, x, y, font, width, justify, lines)
    local label = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlightSmall")
    label:SetPoint("TOPLEFT", x, -y)
    label:SetJustifyH(justify or "LEFT")
    label:SetJustifyV("TOP")
    if width then
        label:SetWidth(width)
        label:SetWordWrap(lines ~= 1)
        if lines then
            label:SetMaxLines(lines)
        end
    end
    label:SetText(text or "")
    return label
end

function W.Button(parent, text, x, y, width, onClick, height)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetPoint("TOPLEFT", x, -y)
    button:SetSize(width, height or 20)
    button:SetText(text)
    button:SetScript("OnClick", function(self, ...)
        onClick(self, ...)
    end)
    return button
end

-- Marks the chosen button of a row. This template has no pushed look that stays.
function W.Pick(button, picked)
    if picked then
        button:LockHighlight()
    else
        button:UnlockHighlight()
    end
end

-- Shows a link, or an item key the way Blizzard's own list does.
function W.ShowItem(item)
    if type(item) == "table" then
        local link = C_AuctionHouse.GetItemKeySampleLink(item)
        if not link then
            GameTooltip:SetItemKey(item.itemID, item.itemLevel or 0, item.itemSuffix or 0, C_AuctionHouse.GetItemKeyRequiredLevel(item))
            return
        end
        item = link
    end
    GameTooltip:SetHyperlink(item)
end

function W.Tooltip(frame, title, text)
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        if text then
            GameTooltip:AddLine(text, 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

-- Clicking a button doesn't take the cursor out of a box, so a typed number can still be waiting.
-- Buttons that act on settings call this first.
local editing

function W.Commit()
    if editing then
        editing:ClearFocus()
    end
end

local function EditBox(parent, x, y, width, onCommit)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetPoint("TOPLEFT", x + 5, -y)
    box:SetSize(width - 5, 20)
    box:SetAutoFocus(false)
    box:SetFontObject("GameFontHighlightSmall")
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEditFocusLost", function(self)
        editing = nil
        self:HighlightText(0, 0)
        onCommit(self)
    end)
    box:SetScript("OnEditFocusGained", function(self)
        editing = self
        self:HighlightText()
    end)
    return box
end
W.EditBox = EditBox

function W.Number(parent, x, y, width, get, set, low, high)
    local box
    box = EditBox(parent, x, y, width, function(self)
        local value = tonumber(self:GetText()) or get()
        value = math.floor(math.min(high or 999999, math.max(low or 0, value)))
        if value ~= get() then
            set(value)
        end
        self:SetText(tostring(get()))
    end)
    box:SetNumeric(true)
    function box:Refresh()
        if not self:HasFocus() then
            self:SetText(tostring(get()))
        end
    end
    box:Refresh()
    return box
end

-- Gold, silver and copper boxes for one price. Copper matters here: Forever allows copper prices.
function W.Money(parent, x, y, get, set)
    local field = { boxes = {} }
    local function Commit()
        local gold = tonumber(field.boxes[1]:GetText()) or 0
        local silver = tonumber(field.boxes[2]:GetText()) or 0
        local copper = tonumber(field.boxes[3]:GetText()) or 0
        local value = gold * 10000 + silver * 100 + copper
        if value ~= get() then
            set(value)
        end
        field:Refresh()
    end
    local at = x
    for index, unit in ipairs({ { 44, "|cffffd700g|r" }, { 30, "|cffc7c7cfs|r" }, { 30, "|cffeda55fc|r" } }) do
        local box = EditBox(parent, at, y, unit[1], Commit)
        box:SetNumeric(true)
        box:SetMaxLetters(index == 1 and 6 or 2)
        field.boxes[index] = box
        W.Text(parent, unit[2], at + unit[1] + 3, y + 5)
        at = at + unit[1] + 14
    end
    for index, box in ipairs(field.boxes) do
        box:SetScript("OnTabPressed", function()
            field.boxes[index % 3 + 1]:SetFocus()
        end)
    end
    function field:Refresh()
        for _, box in ipairs(self.boxes) do
            if box:HasFocus() then
                return
            end
        end
        local value = get()
        self.boxes[1]:SetText(tostring(math.floor(value / 10000)))
        self.boxes[2]:SetText(tostring(math.floor(value / 100) % 100))
        self.boxes[3]:SetText(tostring(value % 100))
    end
    field:Refresh()
    return field
end

function W.Check(parent, text, x, y, get, set, tooltip)
    local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", x, -y)
    check:SetSize(20, 20)
    check.label = W.Text(parent, text, x + 21, y + 5)
    check:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
    end)
    if tooltip then
        W.Tooltip(check, text, tooltip)
    end
    function check:Refresh()
        self:SetChecked(get())
    end
    check:Refresh()
    return check
end

-- A row of buttons where one is picked. options = { { value, label }, ... }
function W.Choice(parent, x, y, width, options, get, set)
    local choice = { buttons = {} }
    local each = math.floor((width - (#options - 1) * 3) / #options)
    for index, option in ipairs(options) do
        local button = W.Button(parent, option[2], x + (index - 1) * (each + 3), y, each, function()
            set(option[1])
            choice:Refresh()
        end)
        choice.buttons[index] = button
    end
    function choice:Refresh()
        for index, option in ipairs(options) do
            local picked = get() == option[1]
            W.Pick(self.buttons[index], picked)
            self.buttons[index]:SetText(picked and W.Color(W.WHITE, option[2]) or option[2])
        end
    end
    choice:Refresh()
    return choice
end

-- A scrolling table. columns = { { label, x, width, justify, sort = fn }, ... }
-- opts = { rows, rowHeight, button = { text, x, width, onClick(item) }, check = { get, set, x }, fill(item) -> cells,
--   tooltip(item) -> link or item ID }
function W.List(parent, x, y, width, columns, opts)
    local list = { data = {}, offset = 0, rows = {}, headers = {} }
    local rowHeight = opts.rowHeight or 18
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", x, -y)
    frame:SetSize(width, 16 + opts.rows * rowHeight)
    list.frame = frame

    for index, column in ipairs(columns) do
        if column.sort then
            local header = CreateFrame("Button", nil, frame)
            header:SetPoint("TOPLEFT", column[2], 0)
            header:SetSize(column[3], 14)
            header.label = W.Text(header, column[1], 0, 1, "GameFontNormalSmall", column[3], column[4], 1)
            header:SetScript("OnClick", function()
                list.descending = list.sortColumn ~= index or not list.descending
                list.sortColumn = index
                list:SetData(list.source or list.data)
            end)
            list.headers[index] = header.label
        else
            list.headers[index] = W.Text(frame, column[1], column[2], 1, "GameFontNormalSmall", column[3], column[4], 1)
            list.headers[index]:SetTextColor(0.62, 0.62, 0.62)
        end
    end

    local track = frame:CreateTexture(nil, "BACKGROUND")
    track:SetColorTexture(1, 1, 1, 0.06)
    track:SetPoint("TOPRIGHT", 0, -16)
    track:SetPoint("BOTTOMRIGHT", 0, 0)
    track:SetWidth(5)
    local thumb = frame:CreateTexture(nil, "ARTWORK")
    thumb:SetColorTexture(0.8, 0.65, 0.2, 0.8)
    thumb:SetWidth(5)
    list.track, list.thumb = track, thumb

    for index = 1, opts.rows do
        local row = CreateFrame("Button", nil, frame)
        row:SetPoint("TOPLEFT", 0, -16 - (index - 1) * rowHeight)
        row:SetSize(width - 8, rowHeight)
        local stripe = row:CreateTexture(nil, "BACKGROUND")
        stripe:SetAllPoints()
        stripe:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0)
        local glow = row:CreateTexture(nil, "HIGHLIGHT")
        glow:SetAllPoints()
        glow:SetColorTexture(1, 0.82, 0, 0.12)
        row.cells = {}
        for cell, column in ipairs(columns) do
            row.cells[cell] = W.Text(row, "", column[2], 4, "GameFontHighlightSmall", column[3], column[4], 1)
        end
        if opts.button then
            row.button = W.Button(row, opts.button[1], opts.button[2], 0, opts.button[3], function()
                if row.item then
                    opts.button[4](row.item)
                end
            end, rowHeight - 1)
        end
        if opts.check then
            row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
            row.check:SetPoint("TOPLEFT", opts.check[3], 0)
            row.check:SetSize(rowHeight, rowHeight)
            row.check:SetScript("OnClick", function(self)
                opts.check[2](row.item, self:GetChecked() and true or false)
            end)
        end
        row:SetScript("OnEnter", function(self)
            local item = self.item
            if not item then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local link = opts.tooltip and opts.tooltip(item)
            if link then
                W.ShowItem(link)
            end
            if opts.explain then
                for _, line in ipairs(opts.explain(item) or {}) do
                    GameTooltip:AddLine(line, 1, 1, 1, true)
                end
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        row:SetScript("OnClick", function(self)
            if self.item and opts.click then
                opts.click(self.item)
            end
        end)
        list.rows[index] = row
    end

    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
        list.offset = list.offset - delta * 3
        list:Draw()
    end)

    function list:SetData(data)
        self.source = data
        local column = self.sortColumn and columns[self.sortColumn]
        if column then
            local sorted = {}
            for index, item in ipairs(data) do
                sorted[index] = item
            end
            local descending = self.descending
            table.sort(sorted, function(a, b)
                local left, right = column.sort(a), column.sort(b)
                if left == right then
                    return tostring(a.key or a.id or a.itemID) < tostring(b.key or b.id or b.itemID)
                end
                if descending then
                    return left > right
                end
                return left < right
            end)
            data = sorted
        end
        self.data = data
        self:Draw()
    end

    function list:Draw()
        local count = #self.data
        self.offset = math.max(0, math.min(self.offset, count - opts.rows))
        for index, row in ipairs(self.rows) do
            local item = self.data[index + self.offset]
            row.item = item
            row:SetShown(item ~= nil)
            if item then
                local cells = opts.fill(item)
                for cell in ipairs(columns) do
                    row.cells[cell]:SetText(cells[cell] or "")
                end
                if row.button then
                    local text, enabled = opts.button[1], true
                    if opts.button[5] then
                        text, enabled = opts.button[5](item)
                    end
                    row.button:SetText(text)
                    row.button:SetEnabled(enabled)
                end
                if row.check then
                    local checked, enabled = opts.check[1](item)
                    row.check:SetChecked(checked)
                    row.check:SetEnabled(enabled ~= false)
                end
            end
        end
        local height = opts.rows * rowHeight
        local scrollable = count > opts.rows
        thumb:SetShown(scrollable)
        track:SetShown(scrollable)
        if scrollable then
            local size = math.max(16, height * opts.rows / count)
            thumb:SetHeight(size)
            thumb:ClearAllPoints()
            thumb:SetPoint("TOPRIGHT", 0, -16 - (height - size) * self.offset / (count - opts.rows))
        end
    end

    list:Draw()
    return list
end

-- "Fast Boots of the Owl", colored by quality, with the suffix in white.
function W.ItemName(itemID, suffixName)
    local item = ns.Items.Get(itemID)
    local quality = item and item.q or 1
    local color = quality == 0 and W.GREY or quality == 2 and "|cff1eff00" or quality == 3 and "|cff0070dd" or W.WHITE
    return W.Color(color, ns.Items.DisplayName(itemID, suffixName))
end

W.Coins = M.Coins
