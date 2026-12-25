-- lua5.1 tests/render.lua <out-dir>   Draws every tab as HTML from the addon's real anchors.
package.path = "tests/?.lua;" .. package.path
local Mock, World = require("mock"), require("world")
local out = assert(arg[1], "usage: render.lua <out-dir>")

local client = Mock.Install({ items = World.items, suffixes = World.suffixes, money = 2283709 })
World.Fill(client)
local ns = client:LoadAddon("SuffixFlip")
for index, pair in ipairs({ { 1, 5, 12000 }, { 2, 5, 9000 }, { 4, 9, 2100 }, { 5, 13, 2600 }, { 7, 5, 8000 }, { 8, 5, 20000 }, { 9, 6, 1900 }, { 10, 14, 1500 }, { 11, 5, 11000 } }) do
    client:Auction(20000 + pair[1], pair[2], pair[3])
    if index % 2 == 1 then
        for _ = 1, 14 do ns.Market.AddSale(20000 + pair[1] .. "|" .. World.suffixes[pair[2]], pair[3] * 3) end
    end
end
for _ = 1, 4 do ns.Market.AddSale("15210|of Shadow Wrath", 366432) end
client:Auction(15210, 5, 65099)
client:Auction(2398, 0, 81)
client:Auction(7074, 0, 2, { count = 40 })
for index, price in ipairs({ 18, 19, 21, 22, 23, 24, 25, 26, 28, 29, 30, 35, 37, 38, 39, 40, 45, 50, 62, 63, 64, 65, 80, 95, 120 }) do
    client:Auction(17056, 0, price, { count = 40 + index * 37 % 150 + (price == 63 and 900 or 0) })
end
client:Auction(2589, 0, 24, { count = 900 })
client:Auction(10940, 0, 900, { count = 90 }) client:Auction(10939, 0, 2500, { count = 90 }) client:Auction(10978, 0, 4000, { count = 90 })
client:Auction(15210, 1, 73200, { mine = true, owner = "Me" })
client:Auction(20001, 9, 5600, { mine = true, owner = "Me" })
client:Auction(20001, 9, 5500)
client:Give(15210, 5, 1) client:Give(20001, 9, 1) client:Give(20002, 5, 1) client:Give(17056, 0, 20) client:Give(17056, 0, 20)
ns.Ledger.Bought({ key = "15210|of Shadow Wrath", itemID = 15210, price = 65099, src = "suffix", sell = 366432 })
ns.Ledger.Bought({ key = "20001|of the Owl", itemID = 20001, price = 2550, src = "suffix", sell = 5000 })
ns.Ledger.Bought({ key = "20002|of Shadow Wrath", itemID = 20002, price = 9000, src = "suffix", sell = 27000 })
ns.Ledger.Bought({ key = "17056|", itemID = 17056, price = 720, qty = 40, src = "dip" })
ns.market.mult["Plate|of the Bear"] = { m = 2.4, n = 31, t = 0 }
ns.set.maxOwn = 3

local function Escape(text)
    return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end
local function Rich(text)
    text = Escape(text)
    text = text:gsub("|c%x%x(%x%x%x%x%x%x)", '<span style="color:#%1">'):gsub("|r", "</span>")
    return (text:gsub("\n", "<br>"))
end
local SIZE = { GameFontNormalLarge = 15, GameFontHighlight = 12, GameFontNormal = 12 }
local COLOR = { GameFontNormal = "#ffd100", GameFontNormalSmall = "#ffd100", GameFontNormalLarge = "#ffd100", GameFontDisableSmall = "#808080" }
local LAYER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4 }

local problems = {}
local function Draw(name)
    client:Advance(0.3)
    local html = { [[<body style="margin:0;background:#1d1712;font-family:Arial,sans-serif"><div style="position:relative;width:1060px;height:580px">
<div style="position:absolute;left:0;top:0;width:800px;height:538px;background:#2b2a29;border:1px solid #7a6233;box-sizing:border-box"></div>
<div style="position:absolute;left:0;top:4px;width:800px;text-align:center;color:#ffd100;font-size:12px">SuffixFlip</div>
<div style="position:absolute;left:-2px;top:-2px;width:54px;height:54px;border-radius:50%;background:#4d6b2c;border:2px solid #7a6233"></div>
<div style="position:absolute;left:10px;top:512px;width:158px;height:19px;border:1px solid #7a6233;color:#fff;font-size:12px;text-align:right">228g 37s 9c&nbsp;</div>]] }
    local texts = {}
    local function Walk(object, depth)
        if not object.shown then return end
        local x, y, w, h = client.Rect(object)
        if x and object.layer ~= "HIGHLIGHT" then
            local box = ("position:absolute;left:%.1fpx;top:%.1fpx;width:%.1fpx;height:%.1fpx;z-index:%d;"):format(x, y, w, h, (object.layer and depth - 1 or depth) * 5 + (LAYER[object.layer] or 0))
            if object.kind == "Texture" and object.color then
                local c = object.color
                html[#html + 1] = ('<div style="%sbackground:rgba(%d,%d,%d,%.2f)"></div>'):format(box, c[1] * 255, c[2] * 255, c[3] * 255, c[4])
            elseif object.kind == "FontString" and (object.text or "") ~= "" then
                local color = object.textColor and ("rgb(%d,%d,%d)"):format(object.textColor[1] * 255, object.textColor[2] * 255, object.textColor[3] * 255) or COLOR[object.font] or "#fff"
                local wrap = object.w and (object.wrap ~= false and "white-space:normal;" or "white-space:nowrap;overflow:hidden;text-overflow:ellipsis;") or "white-space:nowrap;"
                html[#html + 1] = ('<div style="%scolor:%s;font-size:%dpx;line-height:1.05;text-align:%s;%s">%s</div>'):format(box, color, SIZE[object.font] or 10, (object.justify or "left"):lower(), wrap, Rich(object.text))
                local tw, _, lines = client.TextSize(object)
                texts[#texts + 1] = { x, y, object.w and math.min(tw, object.w) or tw, h, client.Plain(object.text), object.justify, w }
                if object.w and object.wrap == false and tw > object.w + 1 then
                    problems[#problems + 1] = ("%s: cut off (%d > %d): %s"):format(name, tw, object.w, client.Plain(object.text))
                elseif object.maxLines and lines > object.maxLines then
                    problems[#problems + 1] = ("%s: %d lines, room for %d: %s"):format(name, lines, object.maxLines, client.Plain(object.text))
                end
            elseif object.kind == "Button" and object.text and not object.fixed then
                local red = object.state == "PUSHED" and "#c01818" or object.enabled and "#6e0d0d" or "#3c3a39"
                html[#html + 1] = ('<div style="%sbackground:%s;color:%s;font-size:11px;line-height:%.0fpx;text-align:center;border:1px solid #000;box-sizing:border-box;border-radius:3px;overflow:hidden">%s</div>'):format(box, red, object.enabled and "#ffd100" or "#888", h, Rich(object.text))
                if #client.Plain(object.text) * 5.9 + 8 > w then
                    problems[#problems + 1] = ("%s: button too narrow (%d): %s"):format(name, w, client.Plain(object.text))
                end
            elseif object.kind == "EditBox" then
                html[#html + 1] = ('<div style="%sbackground:#000;border:1px solid #777;box-sizing:border-box;color:#fff;font-size:11px;line-height:18px;padding-left:3px">%s</div>'):format(box, Escape(object.text or ""))
            elseif object.kind == "CheckButton" then
                html[#html + 1] = ('<div style="%s"><div style="margin:3px;height:70%%;background:#111;border:1px solid #888;color:#ffd100;font-size:11px;line-height:100%%;text-align:center">%s</div></div>'):format(box, object.checked and "&#10003;" or "")
            end
            if x < -1 or x + w > 1045 or y + h > 540 and not object.fixed then
                if object.kind ~= "Frame" then problems[#problems + 1] = ("%s: outside the window: %s %s"):format(name, object.kind, object.text or "") end
            end
        end
        for _, child in ipairs(object.children) do Walk(child, depth + 1) end
    end
    Walk(ns.UI.root, 1)
    for i = 1, #texts do
        for j = i + 1, #texts do
            local a, b = texts[i], texts[j]
            local function Span(t) if t[6] == "RIGHT" then return t[1] + t[7] - t[3], t[1] + t[7] end return t[1], t[1] + t[3] end
            local al, ar = Span(a) local bl, br = Span(b)
            if math.min(ar, br) - math.max(al, bl) > 2 and math.min(a[2] + a[4], b[2] + b[4]) - math.max(a[2], b[2]) > 3 then
                problems[#problems + 1] = ("%s: overlap: %q and %q"):format(name, a[5]:sub(1, 50), b[5]:sub(1, 50))
            end
        end
    end
    html[#html + 1] = "</div></body>"
    local file = assert(io.open(out .. "/" .. name .. ".html", "w"))
    file:write(table.concat(html, "\n"))
    file:close()
end

client:OpenAH()
ns.UI.Open()
ns.UI.Select("suffix")
Draw("suffix-empty")
for _ = 1, 3 do ns.Scan.Start("full") client:Advance(3700) end
for _, auction in ipairs(client.auctions) do if auction.itemID == 2589 then auction.buyout = 9 end end
ns.Scan.Start("full") client:Advance(10)
client:Click(client:Find("Start Scan"))
client:Advance(8)
Draw("suffix")
ns.UI.Select("vendor") client:Click(client:Find("Start Scan")) client:Advance(4)
Draw("vendor")
ns.UI.Select("dip")
Draw("dip-empty")
ns.UI.tabs.dip.Assign("17056")
ns.Dip.Slot(1).max = 47
client.money = 3578 * 4
ns.UI.tabs.dip.Watch(2589, 20)
client:Advance(9)
ns.UI.tabs.dip.Select(1)
Draw("dip")
ns.UI.Select("post") client:Advance(4)
Draw("post")
ns.UI.Select("cancel") client:Advance(4)
Draw("cancel")
ns.UI.Select("names")
Draw("names")
for _, text in ipairs(problems) do print(text) end
print(#problems .. " layout problems")
