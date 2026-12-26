-- A stand-in for the game client: frames with real anchoring, a virtual clock, and a small
-- auction house server. Restricted calls raise an error outside a click, the way the game does.
local Mock = {}

local function Install(options)
    options = options or {}
    local G = setmetatable({}, { __index = _G })
    local self = { G = G, now = 1000, wall = 1766600000, frames = {}, timers = {}, calls = {}, errors = {}, printed = {} }
    G._G = G

    ----------------------------------------------------------------------------------------------
    -- Clock and events
    G.GetTime = function() return self.now end
    G.time = function() return math.floor(self.wall + self.now) end
    G.date = function(fmt) return os.date("!" .. fmt, math.floor(self.wall + self.now)) end
    G.print = function(text) table.insert(self.printed, text) end

    local function AddTimer(delay, fn, every)
        local timer = { at = self.now + math.max(delay, 0.001), fn = fn, every = every }
        function timer:Cancel() self.cancelled = true end
        table.insert(self.timers, timer)
        return timer
    end
    G.C_Timer = {
        After = function(delay, fn) AddTimer(delay, fn) end,
        NewTicker = function(delay, fn) return AddTimer(delay, fn, delay) end,
        NewTimer = function(delay, fn) return AddTimer(delay, fn) end,
    }

    function self:Advance(seconds)
        local stop = self.now + seconds
        while true do
            local best
            for index = #self.timers, 1, -1 do
                local timer = self.timers[index]
                if timer.cancelled then
                    table.remove(self.timers, index)
                elseif timer.at <= stop and (not best or timer.at < best.at) then
                    best = timer
                end
            end
            if not best then
                break
            end
            self.now = math.max(self.now, best.at)
            if best.every then
                best.at = best.at + best.every
            else
                best.cancelled = true
            end
            best.fn(best)
        end
        self.now = stop
    end

    local registered = {}
    function self:Fire(event, ...)
        local list = {}
        for frame in pairs(registered[event] or {}) do
            list[#list + 1] = frame
        end
        for _, frame in ipairs(list) do
            frame.scripts.OnEvent(frame, event, ...)
        end
    end

    ----------------------------------------------------------------------------------------------
    -- Frames
    local Widget = {}
    local meta = { __index = function(object, key)
        local method = Widget[key]
        if method == nil and type(key) == "string" and key:match("^[A-Z]") and key ~= "Text" then
            error("widget has no method " .. key, 2)
        end
        return method
    end }
    local ANCHOR = {
        TOPLEFT = { 0, 0 }, TOP = { 0.5, 0 }, TOPRIGHT = { 1, 0 }, LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 }, RIGHT = { 1, 0.5 },
        BOTTOMLEFT = { 0, 1 }, BOTTOM = { 0.5, 1 }, BOTTOMRIGHT = { 1, 1 },
    }
    local function New(kind, parent, template)
        local object = setmetatable({ kind = kind, parent = parent, template = template, points = {}, scripts = {}, children = {}, shown = true, enabled = true, alpha = 1 }, meta)
        if parent then
            table.insert(parent.children, object)
        end
        table.insert(self.frames, object)
        return object
    end
    function Widget:SetPoint(point, a, b, c, d)
        assert(ANCHOR[point], "bad anchor " .. tostring(point))
        local relative, relativePoint, x, y = self.parent, point, 0, 0
        if type(a) == "number" then
            x, y = a, b
        elseif type(a) == "table" then
            relative = a
            if type(b) == "string" then
                relativePoint, x, y = b, c or 0, d or 0
            elseif type(b) == "number" then
                x, y = b, c
            end
        end
        assert(ANCHOR[relativePoint], "bad relative anchor")
        assert(relative ~= self, "Cannot anchor to itself")
        self.points[point] = { relative, relativePoint, x, y }
    end
    function Widget:ClearAllPoints() self.points = {} end
    function Widget:SetAllPoints(other)
        self.points = { TOPLEFT = { other or self.parent, "TOPLEFT", 0, 0 }, BOTTOMRIGHT = { other or self.parent, "BOTTOMRIGHT", 0, 0 } }
    end
    function Widget:SetSize(w, h) self.w, self.h = w, h end
    function Widget:SetWidth(w) self.w = w end
    function Widget:SetHeight(h) self.h = h end
    local function Plain(text) return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    self.Plain = Plain
    local CHAR = { GameFontNormalLarge = 7.6, GameFontHighlight = 6.2, GameFontNormal = 6.2 }
    local LINE = { GameFontNormalLarge = 16, GameFontHighlight = 12, GameFontNormal = 12 }
    -- Rough text metrics, erring wide, so an overflow here would likely be one in the game.
    function self.TextSize(object)
        local text = Plain(object.text)
        local char, line = CHAR[object.font] or 5.3, LINE[object.font] or 10.5
        local widest, lines = 0, 0
        for part in (text .. "\n"):gmatch("(.-)\n") do
            local width = #part * char
            if object.w and object.w > 0 and object.wrap ~= false and width > object.w then
                -- Greedy word wrap.
                local used = 0
                lines = lines + 1
                for word in part:gmatch("%S+") do
                    local size = (#word + 1) * char
                    if used + size > object.w + char then
                        lines, used = lines + 1, 0
                    end
                    used = used + size
                end
                widest = object.w
            else
                lines = lines + 1
                widest = math.max(widest, width)
            end
        end
        return widest, lines * line, lines
    end
    -- Returns left, top, width, height with y growing downward.
    function self.Rect(object)
        if object.fixed then
            return unpack(object.fixed)
        end
        local w, h = object.w, object.h
        if object.kind == "FontString" then
            local tw, th = self.TextSize(object)
            w, h = w and w > 0 and w or tw, h or th
        end
        local x1, x2, xm, y1, y2, ym
        for point, info in pairs(object.points) do
            local rx, ry, rw, rh = self.Rect(info[1])
            if not rx then return nil end
            local from = ANCHOR[info[2]]
            local px, py = rx + rw * from[1] + info[3], ry + rh * from[2] - info[4]
            local to = ANCHOR[point]
            if to[1] == 0 then x1 = px elseif to[1] == 1 then x2 = px else xm = px end
            if to[2] == 0 then y1 = py elseif to[2] == 1 then y2 = py else ym = py end
        end
        if x1 and x2 then w = x2 - x1 end
        if y1 and y2 then h = y2 - y1 end
        if not next(object.points) then return nil end
        w, h = w or 0, h or 0
        local left = x1 or x2 and x2 - w or xm - w / 2
        local top = y1 or y2 and y2 - h or ym - h / 2
        return left, top, w, h
    end
    function Widget:GetTop() local _, y = Mock.active.Rect(self) return y and -y end
    function Widget:GetRight() local x, _, w = Mock.active.Rect(self) return x and x + w end
    function Widget:GetChildren() return unpack(self.children) end
    function Widget:IsObjectType(kind) return self.kind == kind or kind == "Frame" and self.kind ~= "FontString" and self.kind ~= "Texture" end
    function Widget:GetObjectType() return self.kind end
    local function VisibleChanged(object, was)
        local now = object:IsVisible()
        if was ~= now then
            local script = object.scripts[now and "OnShow" or "OnHide"]
            if script then script(object) end
            for _, child in ipairs(object.children) do
                if child.shown then VisibleChanged(child, was) end
            end
        end
    end
    function Widget:Show() local was = self:IsVisible() self.shown = true VisibleChanged(self, was) end
    function Widget:Hide() local was = self:IsVisible() self.shown = false VisibleChanged(self, was) end
    function Widget:SetShown(value) if value then self:Show() else self:Hide() end end
    function Widget:IsShown() return self.shown end
    function Widget:IsVisible()
        local object = self
        while object do
            if not object.shown then return false end
            object = object.parent
        end
        return true
    end
    function Widget:SetScript(name, fn) self.scripts[name] = fn end
    function Widget:HookScript(name, fn)
        local old = self.scripts[name]
        self.scripts[name] = old and function(...) old(...) fn(...) end or fn
    end
    function Widget:RegisterEvent(event)
        if not Mock.events[event] then error("Attempt to register unknown event " .. event) end
        registered[event] = registered[event] or {}
        registered[event][self] = true
    end
    function Widget:CreateTexture(_, layer) local t = New("Texture", self) t.layer = layer return t end
    function Widget:CreateFontString(_, layer, font) local t = New("FontString", self) t.layer, t.font = layer, font return t end
    function Widget:SetColorTexture(r, g, b, a) assert(r and g and b, "color") self.color = { r, g, b, a or 1 } end
    function Widget:SetTextColor(r, g, b) self.textColor = { r, g, b } end
    function Widget:SetText(text) assert(type(text) == "string" or type(text) == "number", "SetText needs text, got " .. type(text)) self.text = tostring(text) end
    function Widget:GetText() return self.text or "" end
    function Widget:SetJustifyH(v) self.justify = v end
    function Widget:SetJustifyV() end
    function Widget:SetWordWrap(v) self.wrap = v end
    function Widget:SetMaxLines(v) self.maxLines = v end
    function Widget:SetFontObject(v) self.font = v end
    function Widget:SetEnabled(v) assert(type(v) == "boolean", "SetEnabled needs a boolean, got " .. type(v)) self.enabled = v end
    function Widget:SetButtonState(state) self.state = state end
    function Widget:SetChecked(v) self.checked = v and true or false end
    function Widget:GetChecked() return self.checked end
    function Widget:EnableMouseWheel() end
    function Widget:SetAutoFocus() end
    function Widget:SetNumeric() end
    function Widget:SetMaxLetters() end
    function Widget:HighlightText() end
    function Widget:HasFocus() return self.focus or false end
    function Widget:SetFocus() self.focus = true if self.scripts.OnEditFocusGained then self.scripts.OnEditFocusGained(self) end end
    function Widget:LockHighlight() self.locked = true end
    function Widget:UnlockHighlight() self.locked = false end
    function Widget:SetItemKey(itemID, level, suffix) assert(itemID and level and suffix) table.insert(self.lines, "key " .. itemID .. ":" .. suffix) end
    function Widget:ClearFocus() self.focus = false if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end end
    function Widget:AddLine(text) table.insert(self.lines, text) end
    function Widget:AddDoubleLine(a, b) table.insert(self.lines, a .. " " .. b) end
    function Widget:SetOwner() self.lines = {} end
    function Widget:SetHyperlink(link) assert(type(link) == "string") table.insert(self.lines, link) end
    function Widget:SetAmount(v) self.amount = v end
    function Widget:GetAmount() return self.amount end
    G.CreateFrame = function(kind, name, parent, template)
        assert(kind == "Frame" or kind == "Button" or kind == "EditBox" or kind == "CheckButton", "frame type " .. tostring(kind))
        assert(template == nil or options.templates == nil or options.templates[template], "unknown template " .. tostring(template))
        local frame = New(kind, parent, template)
        if name then G[name] = frame end
        -- The tab template has parentArray="Tabs".
        if template == "AuctionHouseFrameDisplayModeTabTemplate" then
            if not rawget(parent, "Tabs") then rawset(parent, "Tabs", {}) end
            table.insert(parent.Tabs, frame)
        end
        return frame
    end
    G.hooksecurefunc = function(object, name, fn)
        if type(object) == "string" then object, name, fn = G, object, name end
        local old = assert(object[name], "nothing to hook: " .. tostring(name))
        object[name] = function(...)
            local results = { old(...) }
            fn(...)
            return unpack(results)
        end
    end
    G.GameTooltip = New("Frame") G.GameTooltip.lines = {} G.GameTooltip.shown = false
    G.ItemRefTooltip = New("Frame")
    G.PanelTemplates_TabResize = function(tab, _, _, min) tab.w, tab.h = math.max(min, 80), 32 end
    G.PanelTemplates_SelectTab = function(tab) tab.selected = true end
    G.PanelTemplates_DeselectTab = function(tab) tab.selected = false end

    self.clicking = false
    function self:Click(button)
        assert(button:IsVisible(), "clicked a hidden button: " .. button:GetText())
        assert(button.enabled, "clicked a disabled button: " .. Plain(button:GetText()))
        self.clicking = true
        if button.kind == "CheckButton" then button.checked = not button.checked end
        local ok, err = pcall(button.scripts.OnClick, button, "LeftButton")
        self.clicking = false
        assert(ok, err)
    end
    function self:Find(text, root)
        for _, frame in ipairs(self.frames) do
            if frame.kind == "Button" and Plain(frame.text) == text and frame:IsVisible() then
                local up = frame
                while up and root and up ~= root do up = up.parent end
                if not root or up then return frame end
            end
        end
    end

    ----------------------------------------------------------------------------------------------
    -- Player
    self.money = options.money or 1000000
    G.GetMoney = function() return self.money end
    G.UnitGUID = function() return "Player-1-0001" end
    G.UnitFactionGroup = function() return "Horde" end
    G.GetRealmName = function() return options.realm or "" end
    G.GetBuildInfo = function() return "1.60.1", "71619", "Dec 22 2026", 16001 end
    G.NUM_BAG_SLOTS, G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4, 5
    G.SlashCmdList = {}
    G.IsLoggedIn = function() return false end
    G.StaticPopup_Hide = function(which) if self.popup == which then self.popup = nil end end

    ----------------------------------------------------------------------------------------------
    -- Items. The client answers nil the first time and sends an event once loaded.
    self.items = options.items or {}
    self.suffixes = options.suffixes or {}
    local loaded = {}
    local function Parse(value)
        if type(value) == "number" then return value, 0 end
        local id = tonumber(tostring(value):match("item:(%d+)"))
        local fields, suffix = {}, 0
        for field in ((tostring(value):match("item:([%-%d:]*)") or "") .. ":"):gmatch("([%-%d]*):") do fields[#fields + 1] = field end
        suffix = tonumber(fields[7]) or (tonumber(fields[13]) == 1 and tonumber(fields[14])) or 0
        return id, suffix
    end
    local function FullName(itemID, suffixID)
        local item = self.items[itemID]
        return item.name .. (suffixID ~= 0 and " " .. assert(self.suffixes[suffixID], "suffix " .. suffixID) or "")
    end
    -- Forever writes a suffix as a bonus ID after the counts; Classic used the seventh field.
    self.classicLinks = options.classicLinks
    function self:Link(itemID, suffixID)
        if not self.classicLinks then
            return ("|cnIQ2:|Hitem:%d::::::::19:1482:::%s::::::|h[%s]|h|r"):format(itemID, (suffixID or 0) ~= 0 and "1:" .. suffixID or "", FullName(itemID, suffixID or 0))
        end
        return ("|cff1eff00|Hitem:%d::::::%d:0:20:::::::::|h[%s]|h|r"):format(itemID, suffixID or 0, FullName(itemID, suffixID or 0))
    end
    local function Load(itemID)
        if loaded[itemID] == nil then
            loaded[itemID] = false
            G.C_Timer.After(0.3, function() loaded[itemID] = true self:Fire("GET_ITEM_INFO_RECEIVED", itemID, true) end)
        end
        return loaded[itemID]
    end
    G.C_Item = {
        GetItemInfo = function(value)
            local id, suffix = Parse(value)
            local item = self.items[id]
            if not item or not Load(id) then return nil end
            return FullName(id, suffix), self:Link(id, suffix), item.quality or 2, item.level or 20, item.req or 15, "", "", item.stack or 1, item.slot or "", 1,
                item.vendor or 0, item.class or 4, item.sub or 1
        end,
        GetItemInfoInstant = function(id)
            local item = self.items[Parse(id)]
            return id, "", "", item.slot or "", 1, item.class or 4, item.sub or 1
        end,
        RequestLoadItemDataByID = function(id) Load(id) end,
        DoesItemExist = function(location) return self.bags[location.bag] ~= nil and self.bags[location.bag][location.slot] ~= nil end,
        GetItemLink = function(location) local i = self.bags[location.bag][location.slot] return i and self:Link(i.itemID, i.suffix) end,
    }
    G.ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    self.bags = { [0] = {}, {}, {}, {}, {}, {} }
    G.C_Container = {
        GetContainerNumSlots = function(bag) return bag <= 4 and 16 or 0 end,
        GetContainerItemInfo = function(bag, slot)
            local item = self.bags[bag] and self.bags[bag][slot]
            return item and { itemID = item.itemID, stackCount = item.count, hyperlink = self:Link(item.itemID, item.suffix), isBound = item.bound or false,
                isLocked = false, hasNoValue = false, quality = 2 }
        end,
        UseContainerItem = function(bag, slot)
            assert(self.clicking, "UseContainerItem outside a click")
            local item = self.bags[bag][slot]
            self.money = self.money + self.items[item.itemID].vendor * item.count
            self.vendored = (self.vendored or 0) + item.count
            self.bags[bag][slot] = nil
        end,
    }
    function self:Give(itemID, suffix, count, bound)
        for bag = 0, 4 do
            for slot = 1, 16 do
                if not self.bags[bag][slot] then
                    self.bags[bag][slot] = { itemID = itemID, suffix = suffix or 0, count = count or 1, bound = bound }
                    return bag, slot
                end
            end
        end
    end

    ----------------------------------------------------------------------------------------------
    -- The auction house
    self.auctions, self.nextID = {}, 5000
    self.ready, self.messages = true, {}
    local PAGE = options.page or 500
    local function Names(list)
        local out = {}
        for index, name in ipairs(list) do out[name] = index - 1 end
        return out
    end
    G.Enum = {
        AuctionHouseSortOrder = Names({ "Price", "Name", "Level", "Bid", "Buyout", "TimeRemaining" }),
        AuctionHouseFilter = { UncommonQuality = 8, RareQuality = 9 },
        ItemCommodityStatus = { Unknown = 0, Item = 1, Commodity = 2 },
        AuctionStatus = { Active = 0, Sold = 1 },
        AuctionHouseError = { NotEnoughMoney = 0, HigherBid = 1, BidIncrement = 2, BidOwn = 3, ItemNotFound = 4, DatabaseError = 10 },
        TooltipDataType = { Item = 0 },
    }
    G.TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) self.tooltipHook = fn end }

    function self:Auction(itemID, suffix, buyout, fields)
        self.nextID = self.nextID + 1
        local auction = { id = self.nextID, itemID = itemID, suffix = suffix or 0, buyout = buyout, count = 1, owner = "Seller" .. self.nextID, expires = self.now + 80000 }
        for key, value in pairs(fields or {}) do auction[key] = value end
        table.insert(self.auctions, auction)
        return auction
    end
    function self:Remove(auction)
        for index, other in ipairs(self.auctions) do
            if other == auction then table.remove(self.auctions, index) return true end
        end
    end
    local function Commodity(itemID) return self.items[itemID].commodity or false end
    local function Key(itemID, suffix) return { itemID = itemID, itemLevel = 0, itemSuffix = suffix or 0, battlePetSpeciesID = 0 } end

    -- Every query costs one throttled message; the next needs the system to be ready again.
    local function Send(name, answer)
        self.calls[name] = (self.calls[name] or 0) + 1
        table.insert(self.messages, self.now)
        if not self.ready then
            self.dropped = (self.dropped or 0) + 1
            G.C_Timer.After(0.01, function() self:Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end)
            return
        end
        self.ready = false
        G.C_Timer.After(0.25, function()
            self.ready = true
            self:Fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        end)
        if self.silent then return end
        G.C_Timer.After(0.2, answer)
    end
    local function Restricted(name)
        if not self.clicking then error(name .. " called without a hardware event", 3) end
        self.calls[name] = (self.calls[name] or 0) + 1
    end

    local browse, browseShown = {}, 0
    local searched, sellSearch = {}, {}
    local function Listed(itemID, suffix, any)
        local list = {}
        for _, auction in ipairs(self.auctions) do
            if auction.itemID == itemID and (any or auction.suffix == suffix) and not auction.sold then list[#list + 1] = auction end
        end
        table.sort(list, function(a, b) if a.buyout ~= b.buyout then return a.buyout < b.buyout end return a.id < b.id end)
        return list
    end
    local quote
    local AH = {}
    G.C_AuctionHouse = AH
    AH.IsThrottledMessageSystemReady = function() return self.ready end
    AH.MakeItemKey = function(itemID, level, suffix, species) return { itemID = itemID, itemLevel = level or 0, itemSuffix = suffix or 0, battlePetSpeciesID = species or 0 } end
    AH.SendBrowseQuery = function(query)
        assert(type(query.searchString) == "string" and type(query.sorts) == "table")
        Send("SendBrowseQuery", function()
            local groups, order = {}, {}
            for _, auction in ipairs(self.auctions) do
                local item = self.items[auction.itemID]
                local pass = not auction.sold and #query.itemClassFilters == 0
                for _, filter in ipairs(query.itemClassFilters) do pass = pass or not auction.sold and filter.classID == (item.class or 4) end
                if #query.filters > 0 then
                    local match = false
                    for _, filter in ipairs(query.filters) do match = match or filter == 6 + (item.quality or 2) end
                    pass = pass and match
                end
                if pass then
                    local id = auction.itemID .. ":" .. auction.suffix
                    if not groups[id] then
                        groups[id] = { itemKey = Key(auction.itemID, auction.suffix), totalQuantity = 0, minPrice = math.huge, containsOwnerItem = false }
                        order[#order + 1] = groups[id]
                    end
                    local row = groups[id]
                    row.totalQuantity = row.totalQuantity + auction.count
                    row.minPrice = math.min(row.minPrice, auction.buyout)
                    row.containsOwnerItem = row.containsOwnerItem or auction.mine or false
                end
            end
            table.sort(order, function(a, b)
                if a.minPrice ~= b.minPrice then return a.minPrice < b.minPrice end
                if a.itemKey.itemID ~= b.itemKey.itemID then return a.itemKey.itemID < b.itemKey.itemID end
                return a.itemKey.itemSuffix < b.itemKey.itemSuffix
            end)
            browse, browseShown = order, math.min(PAGE, #order)
            self:Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        end)
    end
    AH.GetBrowseResults = function() local out = {} for i = 1, browseShown do out[i] = browse[i] end return out end
    AH.HasFullBrowseResults = function() return browseShown >= #browse end
    AH.RequestMoreBrowseResults = function()
        Send("RequestMoreBrowseResults", function()
            local added = {}
            for i = browseShown + 1, math.min(browseShown + PAGE, #browse) do added[#added + 1] = browse[i] end
            browseShown = browseShown + #added
            self:Fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", added)
        end)
    end
    AH.SendSearchQuery = function(key, sorts, separate)
        assert(key.itemID and type(sorts) == "table" and type(separate) == "boolean")
        Send("SendSearchQuery", function()
            searched[key.itemID .. ":" .. key.itemSuffix] = Listed(key.itemID, key.itemSuffix)
            if Commodity(key.itemID) then
                self:Fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
            else
                self:Fire("ITEM_SEARCH_RESULTS_UPDATED", Key(key.itemID, key.itemSuffix), nil)
            end
        end)
    end
    AH.SendSellSearchQuery = function(key, sorts, separate)
        assert(key.itemLevel == 0 and key.itemSuffix == 0, "sell search needs a bare key")
        assert((self.items[key.itemID].class or 4) == 2 or (self.items[key.itemID].class or 4) == 4, "sell search is for equipment")
        assert(type(sorts) == "table" and type(separate) == "boolean")
        Send("SendSellSearchQuery", function()
            sellSearch[key.itemID] = Listed(key.itemID, 0, true)
            searched[key.itemID .. ":0"] = sellSearch[key.itemID]
            self:Fire("ITEM_SEARCH_RESULTS_UPDATED", Key(key.itemID, 0), nil)
        end)
    end
    local function Results(key) return searched[key.itemID .. ":" .. (key.itemSuffix or 0)] or {} end
    AH.GetNumItemSearchResults = function(key) return #Results(key) end
    AH.HasFullItemSearchResults = function(key) return searched[key.itemID .. ":" .. (key.itemSuffix or 0)] ~= nil end
    AH.GetItemSearchResultInfo = function(key, index)
        local auction = Results(key)[index]
        if not auction then return nil end
        return { itemKey = Key(auction.itemID, auction.suffix), owners = { auction.owner }, totalNumberOfOwners = 1, timeLeft = 2, auctionID = auction.id, quantity = 1,
            itemLink = self:Link(auction.itemID, auction.suffix), containsOwnerItem = auction.mine or false, containsAccountItem = false,
            buyoutAmount = auction.buyout > 0 and auction.buyout or nil, timeLeftSeconds = math.floor(auction.expires - self.now) }
    end
    AH.GetTimeLeftBandInfo = function() return 7200, 43200 end
    AH.GetItemKeyInfo = function(key)
        if not Load(key.itemID) then return nil end
        return { itemID = key.itemID, itemName = FullName(key.itemID, key.itemSuffix), quality = 2, isCommodity = Commodity(key.itemID), isEquipment = not Commodity(key.itemID) }
    end
    AH.GetItemKeySampleLink = function() return nil end
    AH.GetItemKeyRequiredLevel = function() return 15 end
    AH.HasFullCommoditySearchResults = function(itemID) return searched[itemID .. ":0"] ~= nil end
    AH.GetNumCommoditySearchResults = function(itemID) return #(searched[itemID .. ":0"] or {}) end
    AH.GetCommoditySearchResultInfo = function(itemID, index)
        local auction = searched[itemID .. ":0"][index]
        return { itemID = itemID, quantity = auction.count, unitPrice = auction.buyout, auctionID = auction.id, owners = { auction.owner }, numOwnerItems = auction.mine and auction.count or 0,
            containsOwnerItem = auction.mine or false, containsAccountItem = false }
    end
    AH.PlaceBid = function(auctionID, amount)
        Restricted("PlaceBid")
        G.C_Timer.After(0.3, function()
            for _, auction in ipairs(self.auctions) do
                if auction.id == auctionID and not auction.sold then
                    assert(auction.buyout == amount, "bid does not match the buyout")
                    if amount > self.money then self:Fire("AUCTION_HOUSE_SHOW_ERROR", 0) return end
                    self.money = self.money - amount
                    self:Remove(auction)
                    self:Give(auction.itemID, auction.suffix, 1)
                    self:Fire("PLAYER_MONEY")
                    self:Fire("AUCTION_HOUSE_PURCHASE_COMPLETED", auctionID)
                    return
                end
            end
            self:Fire("AUCTION_HOUSE_SHOW_ERROR", 4)
        end)
    end
    AH.StartCommoditiesPurchase = function(itemID, quantity)
        Restricted("StartCommoditiesPurchase")
        G.C_Timer.After(0.2, function()
            local total, left = 0, quantity
            for _, auction in ipairs(Listed(itemID, 0)) do
                if not auction.mine then
                    local take = math.min(left, auction.count)
                    total, left = total + take * auction.buyout, left - take
                end
            end
            if left > 0 then self:Fire("COMMODITY_PRICE_UNAVAILABLE") return end
            quote = { itemID = itemID, quantity = quantity, total = total }
            self:Fire("COMMODITY_PRICE_UPDATED", math.floor(total / quantity), total)
        end)
    end
    AH.CancelCommoditiesPurchase = function() quote = nil self.calls.CancelCommoditiesPurchase = (self.calls.CancelCommoditiesPurchase or 0) + 1 end
    AH.ConfirmCommoditiesPurchase = function(itemID, quantity)
        assert(quote and quote.itemID == itemID and quote.quantity == quantity, "confirm without a quote")
        local current = quote
        quote = nil
        G.C_Timer.After(0.2, function()
            local left = quantity
            for _, auction in ipairs(Listed(itemID, 0)) do
                if not auction.mine and left > 0 then
                    local take = math.min(left, auction.count)
                    auction.count, left = auction.count - take, left - take
                    if auction.count == 0 then self:Remove(auction) end
                end
            end
            self.money = self.money - current.total
            self:Give(itemID, 0, quantity)
            self:Fire("PLAYER_MONEY")
            self:Fire("COMMODITY_PURCHASE_SUCCEEDED")
        end)
    end
    AH.IsSellItemValid = function(location) local i = self.bags[location.bag][location.slot] return i ~= nil and not i.bound end
    AH.GetItemCommodityStatus = function(location) return Commodity(self.bags[location.bag][location.slot].itemID) and 2 or 1 end
    AH.CalculateItemDeposit = function(location, duration, quantity) return math.max(1, math.floor(self.items[self.bags[location.bag][location.slot].itemID].vendor * ({ 0.05, 0.2, 0.6 })[duration]) * quantity) end
    AH.CalculateCommodityDeposit = function(itemID, duration, quantity) return math.max(1, math.floor(self.items[itemID].vendor * ({ 0.05, 0.2, 0.6 })[duration] * quantity)) end
    local function Post(location, duration, quantity, unit)
        assert(unit and unit > 0 and unit == math.floor(unit), "price must be a whole number")
        assert(duration >= 1 and duration <= 3)
        local item = assert(self.bags[location.bag][location.slot], "nothing there")
        G.C_Timer.After(0.2, function()
            item.count = item.count - quantity
            if item.count <= 0 then self.bags[location.bag][location.slot] = nil end
            local auction = self:Auction(item.itemID, item.suffix, unit, { mine = true, owner = "Me", count = quantity, expires = self.now + ({ 7200, 28800, 86400 })[duration] })
            self:Fire("AUCTION_HOUSE_AUCTION_CREATED", auction.id)
        end)
    end
    AH.PostItem = function(location, duration, quantity, bid, buyout)
        Restricted("PostItem")
        if self.warnPost then
            G.C_Timer.After(0.1, function() self.popup = "AUCTION_HOUSE_POST_WARNING" self:Fire("AUCTION_HOUSE_POST_WARNING") end)
            return true
        end
        Post(location, duration, quantity, buyout)
        return false
    end
    AH.ConfirmPostItem = function(location, duration, quantity, _, buyout) Restricted("ConfirmPostItem") Post(location, duration, quantity, buyout) end
    AH.PostCommodity = function(location, duration, quantity, unit) Restricted("PostCommodity") Post(location, duration, quantity, unit) return false end
    AH.ConfirmPostCommodity = AH.PostCommodity
    AH.QueryOwnedAuctions = function(sorts)
        assert(type(sorts) == "table")
        Send("QueryOwnedAuctions", function() self:Fire("OWNED_AUCTIONS_UPDATED") end)
    end
    AH.HasFullOwnedAuctionResults = function() return self.ownedPartial ~= true end
    AH.SupportsCopperValues = function() return self.noCopper ~= true end
    AH.GetOwnedAuctions = function()
        local out = {}
        for _, auction in ipairs(self.auctions) do
            if auction.mine then
                out[#out + 1] = { auctionID = auction.id, itemKey = Key(auction.itemID, auction.suffix), itemLink = self:Link(auction.itemID, auction.suffix), status = auction.sold and 1 or 0,
                    quantity = auction.count, timeLeftSeconds = math.floor(auction.expires - self.now), buyoutAmount = auction.buyout }
            end
        end
        return out
    end
    AH.CanCancelAuction = function() return true end
    AH.GetCancelCost = function() return 0 end
    AH.CancelAuction = function(id)
        Restricted("CancelAuction")
        G.C_Timer.After(0.2, function()
            for _, auction in ipairs(self.auctions) do
                if auction.id == id then self:Remove(auction) self:Fire("AUCTION_CANCELED", id) return end
            end
        end)
    end
    self.inbox = {}
    G.GetInboxInvoiceInfo = function(index)
        local mail = self.inbox[index]
        if mail then return "seller", mail.name, "Buyer", mail.price, mail.price, 0, math.floor(mail.price * 0.05), 0, 0, 0, mail.count or 1, false end
    end
    G.TakeInboxMoney = function() end
    G.AutoLootMailItem = function() end

    ----------------------------------------------------------------------------------------------
    -- Blizzard's window, loaded on first open
    G.MerchantFrame = New("Frame") G.MerchantFrame.fixed = { 0, 0, 336, 444 }
    function self:OpenAH()
        if not G.AuctionHouseFrame then
            local frame = New("Frame")
            frame.fixed, frame.shown = { 0, 0, 800, 538 }, true
            frame.Tabs = {}
            for index, label in ipairs({ "Buy", "Sell", "Auctions" }) do
                local tab = New("Button", frame, "tab")
                tab.text, tab.fixed = label, { 18 + (index - 1) * 75, 536, 80, 32 }
                frame.Tabs[index] = tab
            end
            rawset(frame, "SetDisplayMode", function(object, mode) object.displayMode = mode end)
            rawset(frame, "SetTitle", function(object, title) object.title = title end)
            local sell = New("Frame", frame)
            sell.fixed, sell.shown = { 0, 60, 400, 440 }, false
            rawset(sell, "GetItem", function(object) return object.item end)
            rawset(sell, "SetItem", function(object, location) object.item = location end)
            sell.PriceInput, sell.PostButton = New("Frame", sell), New("Button", sell)
            frame.ItemSellFrame = sell
            G.AuctionHouseFrame = frame
        end
        G.AuctionHouseFrame:Show()
        self:Fire("AUCTION_HOUSE_SHOW")
        self:Advance(0.1)
    end
    function self:CloseAH()
        self:Fire("AUCTION_HOUSE_CLOSED")
        G.AuctionHouseFrame:Hide()
    end

    ----------------------------------------------------------------------------------------------
    -- Loads the addon in .toc order, sharing one namespace, like the game does.
    function self:LoadAddon(dir, saved)
        G.SuffixFlipDB = saved
        local ns = {}
        for line in io.lines(dir .. "/SuffixFlip.toc") do
            line = line:gsub("%s+$", "")
            if line ~= "" and not line:match("^#") then
                local path = dir .. "/" .. line:gsub("\\", "/")
                local chunk = assert(loadfile(path))
                setfenv(chunk, G)
                chunk("SuffixFlip", ns)
            end
        end
        self:Fire("ADDON_LOADED", "SuffixFlip")
        self:Fire("PLAYER_LOGIN")
        self.ns = ns
        return ns
    end
    Mock.active = self
    return self
end

Mock.events = setmetatable({}, { __index = function() return true end })
Mock.Install = Install

-- Restricts RegisterEvent to events Blizzard documents, when given that list.
function Mock.KnownEvents(list)
    Mock.events = list
end

return Mock
