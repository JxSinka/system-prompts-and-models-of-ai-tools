-- Namespace, saved settings, and two small buses: game events and addon messages.
local ADDON, ns = ...

ns.name = "SuffixFlip"
ns.version = "1.1.0"

local frame = CreateFrame("Frame")
local handlers = {}

-- Subscribes to a game event. Returns false when this client doesn't know the event, since
-- RegisterEvent raises an error for an unknown name.
function ns.On(event, fn)
    if not handlers[event] then
        if not pcall(frame.RegisterEvent, frame, event) then
            ns.missingEvents = ns.missingEvents or {}
            table.insert(ns.missingEvents, event)
            return false
        end
        handlers[event] = {}
    end
    table.insert(handlers[event], fn)
    return true
end

frame:SetScript("OnEvent", function(_, event, ...)
    for _, fn in ipairs(handlers[event] or {}) do
        fn(...)
    end
end)

local listeners = {}

function ns.Listen(message, fn)
    listeners[message] = listeners[message] or {}
    table.insert(listeners[message], fn)
end

function ns.Fire(message, ...)
    for _, fn in ipairs(listeners[message] or {}) do
        fn(...)
    end
end

function ns.Print(text, ...)
    if select("#", ...) > 0 then
        text = text:format(...)
    end
    print("|cffffd100SuffixFlip:|r " .. text)
end

ns.status = { "Ready", "" }

function ns.SetStatus(line1, line2)
    if line1 then
        ns.status[1] = line1
    end
    if line2 then
        ns.status[2] = line2
    end
    ns.Fire("STATUS")
end

-- Wall clock. Saved data needs it; GetTime() restarts with the client.
function ns.Now()
    return time()
end

ns.defaults = {
    -- Suffix tab. 0 means the rule is not used.
    maxResale = 0,
    maxBuy = 0,
    minProfitPct = 60,
    minSales = 3,
    countVanished = true,
    includeRare = false,
    learnSales = true,
    estimateHaircut = 20,
    -- Money management
    reservePct = 10,
    maxPctPerBuy = 0, -- 0 picks a share by purse size
    maxOwn = 2,
    relists = 5, -- deposits a gear buy must be able to lose and still pay
    maxInGear = 50, -- share of everything owned that may sit in unsold gear
    trustEst = false,
    wheel = false,
    -- Vendor tab
    vendorMinProfit = 1,
    vendorMaxPrice = 0, -- 0 follows the purse
    disenchantMinProfit = 100,
    threadCost = 10,
    -- Dip Watch
    dipBuyPct = 33,
    dipMargin = 20,
    dipDropPct = 40,
    slots = {},
    -- Post tab
    gearDuration = 3,
    shorten = 0,
    dipDuration = 2,
    dipPriceHours = 24,
    gearMinPrice = 2000,
    latePct = 10, -- profit still asked once a piece has been held for a day
    showFrom = { dip = true, suffix = true, vendor = true, disenchant = true, other = true },
    -- Cancel tab
    cancelTied = true,
    cancelIgnorePct = 0,
    cancelMaxLoss = 2, -- percent of the price a cancel may cost
    -- Other
    goal = 10000000,
    tooltip = true,
}

local function FillDefaults(target, defaults)
    for key, value in pairs(defaults) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then
                target[key] = {}
            end
            FillDefaults(target[key], value)
        elseif type(target[key]) ~= type(value) then
            target[key] = value
        end
    end
end

-- GetRealmName() can be empty on Forever and can differ between logins, so each character keeps the
-- market it was first given. Nothing is kept while the realm, faction or character is still unknown.
local function PickMarket(db)
    local guid, faction = UnitGUID("player"), UnitFactionGroup("player")
    local known = guid and db.marketOf[guid]
    if known then
        return known, true
    end
    local realm = GetRealmName and GetRealmName() or ""
    local side = "|" .. (faction or "Neutral")
    if realm ~= "" then
        local id = realm .. side
        -- Prices gathered before the realm had a name move over to it.
        if faction and not db.markets[id] and db.markets["Forever" .. side] then
            db.markets[id], db.markets["Forever" .. side] = db.markets["Forever" .. side], nil
        end
        return id, guid ~= nil and faction ~= nil
    end
    local only, count = nil, 0
    for id in pairs(db.markets) do
        if id:sub(-#side) == side then
            only, count = id, count + 1
        end
    end
    return count == 1 and only or "Forever" .. side, false
end

function ns.UseMarket(id, keep)
    local db = ns.db
    if keep and UnitGUID("player") then
        db.marketOf[UnitGUID("player")] = id
    end
    db.markets[id] = db.markets[id] or {}
    local market = db.markets[id]
    for _, key in ipairs({ "price", "sales", "mult", "snap", "flow", "buys", "posted", "days", "crafts", "cancels" }) do
        market[key] = market[key] or {}
    end
    ns.marketID = id
    ns.market = market
end

function ns.InitDB()
    if type(SuffixFlipDB) ~= "table" then
        SuffixFlipDB = {}
    end
    local db = SuffixFlipDB
    db.version = 1
    db.settings = db.settings or {}
    db.items = db.items or {} -- facts about items, the same on every realm
    db.suffixNames = db.suffixNames or {} -- random property ID -> "of the Monkey"
    db.markets = db.markets or {}
    db.marketOf = db.marketOf or {}
    FillDefaults(db.settings, ns.defaults)
    ns.db = db
    ns.set = db.settings
    ns.UseMarket(PickMarket(db))
end

local loaded, started = false, false

local function Start()
    if loaded and not started then
        started = true
        ns.InitDB()
        ns.Fire("LOADED")
    end
end

-- The character's realm and faction are only sure to be there at PLAYER_LOGIN.
ns.On("ADDON_LOADED", function(name)
    if name == ADDON then
        loaded = true
        if IsLoggedIn() then
            Start()
        end
    end
end)
ns.On("PLAYER_LOGIN", Start)
