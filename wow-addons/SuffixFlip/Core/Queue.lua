-- Every search shares one server throttle with Blizzard's own tabs. This sends one request at a
-- time, only when the client says it is ready, and steps aside when the player uses the window.
local _, ns = ...

local Q = { list = {}, sent = {} }
ns.Queue = Q

Q.PER_MINUTE = 85 -- item searches are capped at 100 a minute; leave some for the player's clicks
Q.TIMEOUT = 8
Q.YIELD = 2 -- seconds to stay quiet after Blizzard's own tabs send something

local active
local ours = false
local quietUntil = 0
local heldUntil = 0

-- request = { name, send = fn, events = { EVENT = fn(...) -> true when it answers this request },
--   done = fn(ok), retries = n, front = true to jump the queue, alive = fn }
function Q.Push(request)
    if request.front then
        table.insert(Q.list, 1, request)
    else
        table.insert(Q.list, request)
    end
    return request
end

function Q.Clear(group)
    for index = #Q.list, 1, -1 do
        if not group or Q.list[index].group == group then
            table.remove(Q.list, index)
        end
    end
    if active and (not group or active.group == group) then
        active = nil
    end
end

function Q.Active()
    return active
end

function Q.Has(group)
    if active and active.group == group then
        return true
    end
    for _, request in ipairs(Q.list) do
        if request.group == group then
            return true
        end
    end
    return false
end

-- Keeps background searches from taking the throttle while the player is about to click Buy.
function Q.Hold(seconds)
    heldUntil = GetTime() + seconds
end

function Q.Release()
    heldUntil = 0
end

function Q.Ready()
    return C_AuctionHouse.IsThrottledMessageSystemReady()
end

function Q.Budget()
    local now = GetTime()
    while Q.sent[1] and now - Q.sent[1] >= 60 do
        table.remove(Q.sent, 1)
    end
    return Q.PER_MINUTE - #Q.sent
end

local function Finish(ok)
    local request = active
    active = nil
    if request and request.done then
        request.done(ok)
    end
end

local function TrySend()
    if active or #Q.list == 0 or not ns.atAuctionHouse then
        return
    end
    local now = GetTime()
    if not ns.PanelShown() or now < quietUntil or not Q.Ready() or Q.Budget() <= 0 then
        return
    end
    if now < heldUntil and not Q.list[1].front then
        return
    end
    active = table.remove(Q.list, 1)
    active.started = now
    active.tries = (active.tries or 0) + 1
    table.insert(Q.sent, now)
    ours = true
    local ok, err = pcall(active.send)
    ours = false
    if not ok then
        ns.lastError = tostring(err)
        ns.SetStatus("Search failed: " .. ns.lastError)
        Finish(false)
    end
end

function Q.OnUpdate()
    if active and GetTime() - active.started > Q.TIMEOUT then
        local request = active
        if request.tries <= (request.retries or 1) then
            active = nil
            table.insert(Q.list, 1, request)
        else
            Finish(false)
        end
    end
    TrySend()
end

for _, event in ipairs({
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
    "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "COMMODITY_SEARCH_RESULTS_UPDATED",
    "COMMODITY_SEARCH_RESULTS_RECEIVED",
    "OWNED_AUCTIONS_UPDATED",
}) do
    ns.On(event, function(...)
        local handler = active and active.events and active.events[event]
        if handler then
            local request = active
            local answered = handler(...)
            if answered and active == request then
                Finish(answered ~= "failed")
            end
        end
    end)
end

-- The server dropped the message, so send it again.
ns.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
    if active then
        local request = active
        active = nil
        if request.tries <= 3 then
            table.insert(Q.list, 1, request)
        elseif request.done then
            request.done(false)
        end
    end
end)

ns.Listen("LOADED", function()
    for _, name in ipairs({ "SendBrowseQuery", "SendSearchQuery", "SendSellSearchQuery", "SearchForItemKeys", "SearchForFavorites",
        "RequestMoreBrowseResults" }) do
        if C_AuctionHouse[name] then
            hooksecurefunc(C_AuctionHouse, name, function()
                if not ours then
                    quietUntil = GetTime() + Q.YIELD
                    ns.Fire("FOREIGN_SEARCH", name)
                end
            end)
        end
    end
    C_Timer.NewTicker(0.1, Q.OnUpdate)
end)
