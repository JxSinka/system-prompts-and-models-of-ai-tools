-- Items and suffixes used by the tests. Prices come from the video where it shows them.
local World = {}

World.suffixes = {
    [1] = "of Intellect", [2] = "of the Channeler", [3] = "of the Elder", [4] = "of Fiery Wrath", [5] = "of Shadow Wrath",
    [6] = "of Spirit", [7] = "of Healing", [8] = "of Magic", [9] = "of the Owl", [10] = "of Stamina", [605] = "of the Monkey",
    [606] = "of the Monkey", [11] = "of the Bear", [12] = "of the Tiger", [13] = "of the Eagle", [14] = "of the Whale",
}

World.items = {
    [15210] = { name = "Lunar Wand", class = 2, sub = 19, level = 50, req = 45, vendor = 12000 },
    [10210] = { name = "Elegant Mantle", class = 4, sub = 1, level = 55, req = 50, vendor = 6000 },
    [12967] = { name = "War Knife", class = 2, sub = 15, level = 20, req = 15, vendor = 900 },
    [2835] = { name = "Rough Stone", class = 7, sub = 0, quality = 1, vendor = 2, stack = 20, commodity = true },
    [17056] = { name = "Light Feather", class = 15, sub = 0, quality = 1, vendor = 5, stack = 20, commodity = true },
    [2589] = { name = "Linen Cloth", class = 7, sub = 0, quality = 1, vendor = 13, stack = 20, commodity = true },
    [4238] = { name = "Linen Bag", class = 1, sub = 0, quality = 1, vendor = 200 },
    [7074] = { name = "Chipped Claw", class = 7, sub = 0, quality = 0, vendor = 4, stack = 5, commodity = true },
    [2398] = { name = "Worn Mail Boots", class = 4, sub = 3, quality = 0, vendor = 92 },
    [10940] = { name = "Strange Dust", class = 7, sub = 0, quality = 1, vendor = 0, commodity = true },
    [10938] = { name = "Lesser Magic Essence", class = 7, sub = 0, quality = 2, vendor = 0, commodity = true },
    [10939] = { name = "Greater Magic Essence", class = 7, sub = 0, quality = 2, vendor = 0, commodity = true },
    [10978] = { name = "Small Glimmering Shard", class = 7, sub = 0, quality = 3, vendor = 0, commodity = true },
}
-- A spread of cloth greens so multipliers can be learned.
for index = 1, 12 do
    World.items[20000 + index] = { name = "Test Robe " .. index, class = 4, sub = 1, level = 18, req = 13, vendor = 300 + index }
end

function World.Fill(client)
    for suffix, price in pairs({ [1] = 73200, [2] = 81300, [3] = 88400, [4] = 115000 }) do
        client:Auction(15210, suffix, price)
    end
    for index = 1, 12 do
        for _, pair in ipairs({ { 6, 4500 }, { 9, 5000 }, { 10, 5200 }, { 13, 5500 }, { 14, 4800 }, { 5, 50000 } }) do
            client:Auction(20000 + index, pair[1], pair[2] + index * 100)
        end
    end
end

return World
