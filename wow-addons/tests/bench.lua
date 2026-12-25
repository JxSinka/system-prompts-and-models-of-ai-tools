-- lua5.1 tests/bench.lua   Times one suffix pass over a full-size auction house (15,000 names).
package.path = "tests/?.lua;" .. package.path
local Mock, World = require("mock"), require("world")
local items = {}
for index = 1, 1500 do
    items[30000 + index] = { name = "Bench Robe " .. index, class = 4, sub = index % 4 + 1, level = 30, vendor = 100 }
end
local suffixes = {}
for index = 1, 10 do suffixes[index] = World.suffixes[index] end
local client = Mock.Install({ items = items, suffixes = suffixes, money = 1e7 })
math.randomseed(7)
for index = 1, 1500 do
    for suffix = 1, 10 do
        client:Auction(30000 + index, suffix, math.random(2000, 9000) * (suffix == 5 and 8 or 1))
    end
end
local ns = client:LoadAddon("SuffixFlip")
local clock, worst, total = os.clock, 0, 0
for name, fn in pairs({ RefreshDeals = ns.Scan.RefreshDeals, LearnMultipliers = ns.Market.LearnMultipliers }) do
    local owner = name == "RefreshDeals" and ns.Scan or ns.Market
    owner[name] = function(...)
        local start = clock()
        local result = fn(...)
        local took = (clock() - start) * 1000
        worst = math.max(worst, took)
        print(("  %s: %.0f ms"):format(name, took))
        return result
    end
end
client:OpenAH() ns.UI.Open() ns.UI.Select("suffix") client:Advance(1)
-- The longest gap between two timer callbacks is the longest freeze a player would feel.
local After = client.G.C_Timer.After
client.G.C_Timer.After = function(delay, fn)
    After(delay, function()
        local start = clock()
        fn()
        worst = math.max(worst, (clock() - start) * 1000)
    end)
end
ns.Scan.Start("suffix")
local start = clock()
client:Advance(40)
total = (clock() - start) * 1000
local pages = client.calls.RequestMoreBrowseResults or 0
print(("%d names, %d pages, %d deals. Slowest single step %.0f ms, whole pass %.0f ms including the simulator."):format(
    ns.Scan.stats.suffix.items, pages + 1, #ns.Scan.deals, worst, total))
