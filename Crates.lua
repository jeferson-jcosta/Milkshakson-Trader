-- Waylaid crates (Merchant's Favor): what each crate in your bags accepts,
-- what you already have for it, and its price at the Auction House.
--
-- Step 1 (this file now): a diagnostic. The game writes the accepted bundles
-- in the crate's own tooltip; before reading them we need the exact lines the
-- Forever client gives (how the amount is written, filled lines, colours).
-- /tr debug crates (Options > Tools) copies the tooltip of every crate-like
-- item in the bags, and keeps it in MilkshaksonTraderDB.crateDebug.
local _, ns = ...
local L = ns.L
local C = {}
ns.Crates = C

local function Call(f, ...)
    if type(f) ~= "function" then return nil end
    local function pack(...) return { n = select("#", ...), ... } end
    local r = pack(pcall(f, ...))
    if r[1] then return (unpack or table.unpack)(r, 2, r.n) end
end

local function BagLast()
    return (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + ((NUM_REAGENTBAG_SLOTS or 0) > 0 and 1 or 0)
end

-- the tooltip lines of a bag slot, as the game gives them (left | right)
function C.TipLines(bag, slot)
    local TI = C_TooltipInfo
    local data = TI and TI.GetBagItem and Call(TI.GetBagItem, bag, slot)
    local out = {}
    for _, l in ipairs(type(data) == "table" and data.lines or {}) do
        local left, right = l.leftText, l.rightText
        if issecretvalue and ((left and issecretvalue(left)) or (right and issecretvalue(right))) then
            out[#out + 1] = "<secret>"
        else
            out[#out + 1] = tostring(left or "") .. ((right and right ~= "") and (" | " .. tostring(right)) or "")
                .. (l.type and (" {t" .. tostring(l.type) .. "}") or "")
        end
    end
    return out
end

-- lines that look like "20 Peacebloom", "Peacebloom x20", "Peacebloom (0/20)"
local function Bundleish(s)
    s = (s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return s:match("^%s*%d+%s*[xX×]?%s+%S") or s:match("%S%s+[xX×]%s*%d+%s*$") or s:match("%(%s*%d+%s*/%s*%d+%s*%)")
        or s:match("%d+%s*/%s*%d+") ~= nil
end

-- crate-like items: several bundle-like lines in the tooltip
function C:Debug()
    local C2 = C_Container
    local lines, saved = {}, {}
    lines[#lines + 1] = ("C_TooltipInfo.GetBagItem: %s"):format(tostring(C_TooltipInfo and C_TooltipInfo.GetBagItem ~= nil))
    if not (C2 and C2.GetContainerNumSlots) then lines[#lines + 1] = "no C_Container"; return lines end
    local seen = {}
    for bag = 0, BagLast() do
        for slot = 1, tonumber(Call(C2.GetContainerNumSlots, bag)) or 0 do
            local info = Call(C2.GetContainerItemInfo, bag, slot)
            local id = type(info) == "table" and info.itemID
            if id and not seen[id] then
                local _, _, _, _, _, classID, subClassID = Call(C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant, id)
                -- weapons and armour never ("1 - 3 damage", "Durability 20 / 20" look like bundles);
                -- every Miscellaneous item (crates are there), and anything else with 2+ bundle lines
                local gear = classID == 2 or classID == 4
                local tip = (not gear) and C.TipLines(bag, slot) or {}
                local n = 0
                for _, t in ipairs(tip) do if Bundleish(t) then n = n + 1 end end
                -- the reagent bag too: crates can sit there (bag 5; the game's own index when it has one)
                local reagentBag = bag == ((Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 5)
                if not gear and (n >= 2 or classID == 15 or reagentBag) then
                    seen[id] = true
                    lines[#lines + 1] = ("#%d %s  class=%s/%s  bag=%d slot=%d  count=%s"):format(id,
                        tostring(info.hyperlink or "?"):gsub("|", "||"), tostring(classID), tostring(subClassID), bag, slot,
                        tostring(info.stackCount))
                    for i, t in ipairs(tip) do lines[#lines + 1] = ("   %d: %s"):format(i, t:gsub("|", "||")) end
                    saved[#saved + 1] = { id = id, tip = tip }
                end
            end
        end
    end
    if #saved == 0 then lines[#lines + 1] = L.CRATE_DBG_NONE end
    local db = ns.Store and ns.Store.Settings and ns.Store:Settings()
    if db then db.crateDebug = { at = date and date("%Y-%m-%d %H:%M:%S") or "", locale = GetLocale and GetLocale(), crates = saved } end
    return lines
end

function C:ShowDebug()
    ns:ShowText(L.CRATE_DBG_TITLE, table.concat(C:Debug(), "\n"))
end
