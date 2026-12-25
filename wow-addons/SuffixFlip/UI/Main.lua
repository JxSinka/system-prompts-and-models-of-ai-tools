-- The tab in the auction house window, its mode buttons, status text and footer.
local _, ns = ...

local W, M = ns.W, ns.Math

local UI = { tabs = {}, order = {} }
ns.UI = UI

-- The window is 800 by 538. Left panel for settings, right area for the current job.
UI.LEFT_X, UI.LEFT_W = 8, 164
UI.RIGHT_X, UI.RIGHT_W = 178, 614
UI.TOP, UI.HEIGHT = 68, 440

local root, status1, status2, footer, startButton
local modeButtons = {}

function ns.PanelShown()
    return root ~= nil and root:IsVisible()
end

-- tab = { id, label, width, Create(left, right), Refresh(), start = fn, stop = fn, running = fn, startText, stopText }
function UI.Register(tab)
    UI.tabs[tab.id] = tab
    table.insert(UI.order, tab)
end

function UI.Current()
    -- Suffix gear needs some gold, so a new character starts on Vendor.
    return UI.tabs[ns.set.mode] or GetMoney() < 10000 and UI.tabs.vendor or UI.tabs.suffix
end

-- Turns wheel notches into presses, when the player has switched that on. A trackpad keeps sending
-- notches after one swipe, so a notch only counts after a pause.
function UI.Wheel(press)
    local last = 0
    return function()
        if not ns.set.wheel then
            return
        end
        local now = GetTime()
        local settled = now - last > 0.5
        last = now
        if settled then
            press()
        end
    end
end

local function UpdateStart()
    local tab = UI.Current()
    if not startButton then
        return
    end
    local running = tab.running and tab.running()
    startButton:SetText(running and (tab.stopText or "Stop Scan") or tab.startText or "Start Scan")
    startButton:SetEnabled(tab.start ~= nil)
    for id, button in pairs(modeButtons) do
        local picked = id == tab.id
        local label = UI.tabs[id] and UI.tabs[id].label or "Full Scan"
        if id == "full" then
            picked = ns.Scan.Running() == "full"
            label = picked and "Stop" or label
        end
        W.Pick(button, picked)
        button:SetText(picked and W.Color(W.WHITE, label) or label)
    end
end

local function UpdateFooter()
    if not footer then
        return
    end
    local soldCount, sold, listedCount, listed = ns.Ledger.Totals()
    footer:SetText(("Sold after cut (%d): %s   Listed (%d): %s   Goal: %d%% of %s"):format(
        soldCount, M.Coins(sold, 2), listedCount, M.Coins(listed, 2),
        math.floor((GetMoney() + sold) / math.max(1, ns.set.goal) * 100), M.Coins(ns.set.goal, 1)))
end
UI.UpdateFooter = UpdateFooter

function UI.Refresh()
    if ns.PanelShown() then
        local tab = UI.Current()
        if tab.Refresh then
            tab.Refresh()
        end
        UpdateStart()
        UpdateFooter()
        ns.Fire("UI_REFRESH")
    end
end

-- Several events can land in one frame; draw once.
local dirty = false
function UI.Dirty()
    if not dirty then
        dirty = true
        C_Timer.After(0.05, function()
            dirty = false
            UI.Refresh()
        end)
    end
end

function UI.Select(id)
    W.Commit()
    local previous = UI.Current()
    ns.set.mode = id
    if previous.id ~= id and previous.leave then
        previous.leave()
    end
    for _, tab in ipairs(UI.order) do
        tab.left:SetShown(tab.id == id)
        tab.right:SetShown(tab.id == id)
    end
    local tab = UI.Current()
    if tab.enter then
        tab.enter()
    end
    UI.Refresh()
end

local function ToggleStart()
    W.Commit()
    local tab = UI.Current()
    if tab.running and tab.running() then
        tab.stop()
    elseif tab.start then
        tab.start()
    end
    UI.Refresh()
end

local function Build()
    root = CreateFrame("Frame", "SuffixFlipFrame", AuctionHouseFrame)
    root:SetAllPoints(AuctionHouseFrame)
    root:Hide()
    UI.root = root

    status1 = W.Text(root, "", 62, 32, "GameFontHighlightSmall", 142, "LEFT", 2)
    status2 = W.Text(root, "", 62, 54, "GameFontDisableSmall", 142, "LEFT", 1)

    local x = 208
    local function Mode(id, label, width, onClick)
        modeButtons[id] = W.Button(root, label, x, 36, width, onClick, 22)
        x = x + width + 3
    end
    Mode("full", "Full Scan", 74, function()
        if ns.Scan.Running() == "full" then
            ns.Scan.Stop()
        else
            ns.Dip.Stop()
            ns.Scan.Start("full")
        end
        UI.Refresh()
    end)
    W.Tooltip(modeButtons.full, "Full Scan", "Reads every item once: price history, dips, vendor and disenchant deals.")
    for _, tab in ipairs(UI.order) do
        Mode(tab.id, tab.label, tab.width, function()
            UI.Select(tab.id)
        end)
    end
    startButton = W.Button(root, "Start Scan", x + 3, 36, 94, ToggleStart, 22)
    UI.startButton = startButton

    for _, tab in ipairs(UI.order) do
        tab.left = W.Panel(root, UI.LEFT_X, UI.TOP, UI.LEFT_W, UI.HEIGHT)
        tab.right = CreateFrame("Frame", nil, root)
        tab.right:SetPoint("TOPLEFT", UI.RIGHT_X, -UI.TOP)
        tab.right:SetSize(UI.RIGHT_W, UI.HEIGHT)
        tab.Create(tab.left, tab.right)
        tab.left:Hide()
        tab.right:Hide()
    end

    footer = W.Text(root, "", UI.RIGHT_X, 515, "GameFontHighlightSmall", UI.RIGHT_W, "RIGHT", 1)

    root:SetScript("OnShow", function()
        UI.Select(UI.Current().id)
        if not ns.Queue.Has("owned") then
            ns.Ledger.QueryOwned(true)
        end
    end)
end

--------------------------------------------------------------------------------------------------
-- The tab button

local function RightmostTab()
    local best = AuctionHouseFrame.Tabs[#AuctionHouseFrame.Tabs]
    local top, right = best:GetTop(), best:GetRight()
    if not top or not right then
        return best
    end
    -- Other addons add tabs of their own beside Blizzard's.
    for _, child in ipairs({ AuctionHouseFrame:GetChildren() }) do
        if child:IsShown() and child:IsObjectType("Button") then
            local childTop, childRight = child:GetTop(), child:GetRight()
            if childTop and childRight and math.abs(childTop - top) < 6 and childRight > right then
                best, right = child, childRight
            end
        end
    end
    return best
end

local ownTab
local selecting = false

local function SelectOwnTab()
    selecting = true
    AuctionHouseFrame:SetDisplayMode({})
    AuctionHouseFrame.displayMode = nil
    selecting = false
    for _, tab in ipairs(AuctionHouseFrame.Tabs) do
        PanelTemplates_DeselectTab(tab)
    end
    PanelTemplates_SelectTab(ownTab)
    AuctionHouseFrame:SetTitle("SuffixFlip")
    root:Show()
end

local function CreateOwnTab()
    -- The template adds itself to its parent's Tabs list, and Blizzard's window loops over that list,
    -- so the tab lives in a frame of its own.
    local beside = RightmostTab()
    local holder = CreateFrame("Frame", nil, AuctionHouseFrame)
    holder:SetAllPoints(AuctionHouseFrame)
    ownTab = CreateFrame("Button", "SuffixFlipTab", holder, "AuctionHouseFrameDisplayModeTabTemplate")
    ownTab:SetText("SuffixFlip")
    PanelTemplates_TabResize(ownTab, 20, nil, 70)
    ownTab:SetPoint("TOPLEFT", beside, "TOPRIGHT", 3, 0)
    PanelTemplates_DeselectTab(ownTab)
    ownTab:SetScript("OnClick", SelectOwnTab)
    hooksecurefunc(AuctionHouseFrame, "SetDisplayMode", function()
        if not selecting then
            root:Hide()
            PanelTemplates_DeselectTab(ownTab)
        end
    end)
end

local function Attach()
    if root or not AuctionHouseFrame then
        return root ~= nil
    end
    Build()
    -- Auctionator and others share this library; using it keeps the tabs in one row.
    local lib = LibStub and LibStub("LibAHTab-1-0", true)
    if lib and pcall(lib.CreateTab, lib, "SuffixFlip", root, "SuffixFlip") then
        UI.Open = function()
            lib:SetSelected("SuffixFlip")
        end
    else
        CreateOwnTab()
        UI.Open = SelectOwnTab
    end
    ns.Fire("UI_BUILT")
    return true
end

ns.On("AUCTION_HOUSE_SHOW", function()
    ns.atAuctionHouse = true
    local tries = 0
    local function Try()
        tries = tries + 1
        if not Attach() and tries < 20 and ns.atAuctionHouse then
            C_Timer.After(0.1, Try)
        end
    end
    -- Next frame, so the window and other addons' tabs are in place.
    C_Timer.After(0, Try)
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
    ns.atAuctionHouse = false
    ns.Queue.Clear()
    ns.Fire("AH_CLOSED")
end)

ns.Listen("STATUS", function()
    if status1 then
        status1:SetText(ns.status[1])
        status2:SetText(ns.status[2])
    end
end)

for _, message in ipairs({ "DEALS", "VENDOR", "CHECKED", "BUYING", "BOUGHT", "COMMODITY_DONE", "DIP", "POST", "CANCEL",
    "SCAN_STATE", "LEDGER", "OWNED" }) do
    ns.Listen(message, UI.Dirty)
end
ns.On("PLAYER_MONEY", UI.Dirty)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", UI.Dirty)

-- Changing a rule re-sorts deals straight away.
function UI.Changed()
    ns.Scan.RefreshDeals()
    UI.Dirty()
end
