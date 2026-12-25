-- Random-suffix names ("of Shadow Wrath") and what each one is worth relative to its item.
local _, ns = ...

local S = {}
ns.Suffix = S

local M = ns.Math

-- Multiples of an item's average price, from the table at 4:26 of the video. The author called it
-- already out of date, so these only stand in until SuffixFlip's own scans outweigh them.
S.seeds = {
    -- The weapon figure is one wand: 36g 64s against the 4.6x he shows at 4:43.
    ["of Shadow Wrath"] = { Cloth = 10.5, Weapon = 4.6 },
    ["of Magic"] = { Cloth = 5.3 },
    ["of Healing"] = { Cloth = 4.1, Leather = 1.7, Mail = 1.6, Plate = 2.0 },
    ["of Frozen Wrath"] = { Cloth = 3.8 },
    ["of the Knight"] = { Mail = 2.0, Plate = 3.2 },
    ["of Holy Wrath"] = { Mail = 2.8, Plate = 3.1 },
    ["of the Bear"] = { Leather = 1.4, Mail = 3.1, Plate = 2.0 },
    ["of the Tiger"] = { Leather = 2.5, Mail = 2.1, Plate = 1.9 },
    ["of the Monkey"] = { Leather = 2.2, Mail = 1.2 },
    ["of Protection"] = { Cloth = 0.9, Leather = 0.6, Mail = 0.8, Plate = 0.9 },
    ["of Spirit"] = { Cloth = 0.9, Leather = 0.6, Mail = 0.8, Plate = 0.9 },
}

-- Names we can recognise at the end of an item name without knowing the base name.
local known = {}
for _, name in ipairs({
    "of the Tiger", "of the Bear", "of the Gorilla", "of the Boar", "of the Monkey", "of the Falcon",
    "of the Wolf", "of the Eagle", "of the Whale", "of the Owl", "of the Champion", "of the Knight",
    "of the Beast", "of the Sorcerer", "of the Channeler", "of the Elder", "of Strength", "of Agility",
    "of Stamina", "of Intellect", "of Spirit", "of Power", "of Healing", "of Magic", "of Marksmanship",
    "of Critical Strike", "of Defense", "of Protection", "of Blocking", "of Eluding", "of Regeneration",
    "of Restoration", "of Concentration", "of Shadow Wrath", "of Frozen Wrath", "of Fiery Wrath",
    "of Nature's Wrath", "of Arcane Wrath", "of Holy Wrath", "of Shadow Resistance", "of Frost Resistance",
    "of Fire Resistance", "of Nature Resistance", "of Arcane Resistance", "of Striking", "of Quality",
    "of Piercing",
}) do
    known[name] = true
end

-- "Lunar Wand of Fiery Wrath", "Lunar Wand" -> "of Fiery Wrath"
function S.Split(fullName, baseName)
    if not fullName then
        return nil
    end
    if baseName and baseName ~= "" and #fullName > #baseName
        and fullName:sub(1, #baseName + 1) == baseName .. " " then
        return fullName:sub(#baseName + 2)
    end
    -- Without the base name, try each " of " from the left so "Robe of the Magi of the Owl" works.
    local from = 1
    while true do
        local start = fullName:find(" of ", from, true)
        if not start then
            return nil
        end
        local tail = fullName:sub(start + 1)
        if known[tail] then
            return tail
        end
        from = start + 1
    end
end

-- The random property ID is the 7th field after "item:".
function S.IDFromLink(link)
    local fields = link and link:match("item:([%-%d:]*)")
    if not fields then
        return nil, 0
    end
    local index, itemID, suffixID = 0, nil, 0
    for field in (fields .. ":"):gmatch("([%-%d]*):") do
        index = index + 1
        if index == 1 then
            itemID = tonumber(field)
        elseif index == 7 then
            suffixID = tonumber(field) or 0
            break
        end
    end
    return itemID, suffixID
end

function S.NameFromLink(link)
    return link and link:match("%[(.-)%]")
end

function S.Key(itemID, suffixName)
    return itemID .. "|" .. (suffixName or "")
end

function S.ParseKey(key)
    local itemID, suffixName = key:match("^(%d+)|(.*)$")
    return tonumber(itemID), suffixName ~= "" and suffixName or nil
end

local ARMOR = { [1] = "Cloth", [2] = "Leather", [3] = "Mail", [4] = "Plate" }

-- The group a multiplier is learned for. Cloaks count as cloth armor in the game data but any
-- class can wear them, so they get their own group.
function S.Group(classID, subclassID, equipLoc)
    if classID == 2 then
        return "Weapon"
    elseif classID ~= 4 then
        return nil
    elseif equipLoc == "INVTYPE_CLOAK" then
        return "Cloak"
    end
    return ARMOR[subclassID] or "Jewelry"
end

S.SEED_WEIGHT = 8 -- a seed counts as this many items
S.MIN_LEARNED = 5 -- items needed before a suffix without a seed gets a multiplier

function S.Multiplier(mult, group, suffixName)
    local seed = S.seeds[suffixName] and S.seeds[suffixName][group]
    local entry = mult[(group or "?") .. "|" .. suffixName]
    if not seed and (not entry or entry.n < S.MIN_LEARNED) then
        return nil
    end
    return M.BlendMultiplier(seed, entry and entry.m, entry and entry.n or 0, S.SEED_WEIGHT), seed, entry
end
