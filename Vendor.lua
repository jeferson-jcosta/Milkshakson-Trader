-- Vendor flips: Auction House listings cheaper than what an NPC vendor pays
-- for the item. Buy on the AH, collect from the mailbox, sell to any vendor.
-- No AH cut, no deposit: profit = vendor price x quantity - what you paid.
--
-- Data from the game alone: the empty browse search (every item with its
-- lowest price, no 15 min limit) gives the candidates (lowest price under
-- the vendor price from C_Item.GetItemInfo); each candidate is then searched
-- for its real listings - commodities (cloth, herbs...) as price tiers, other
-- items (gear) as single auctions. Every purchase is confirmed by the player.
-- At a merchant, a button sells what was bought for this (stacks that are
-- not bigger than what you bought; never your own items).
local _, ns = ...
local L = ns.L
local V = {}
ns.Vendor = V

local MAX_SEARCH = 60     -- candidates searched one by one
local FRESH = 60          -- seconds a search stays fresh for buying
local TIMEOUT = 4         -- no answer to a search
local BROWSE_WAIT = 30    -- browse never completes: go on with what came

local F, settings
local scan                -- { phase = "browse"|"search", seen = {}, n = }
local queue, searching = {}, nil
local found = {}          -- itemID -> { listings, sell, commodity, key, at, r }
local quote               -- purchase being confirmed

V.EVENTS = { "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR", "MERCHANT_SHOW", "MERCHANT_CLOSED" }
-- registered with Flip's events (Trader.lua registers ns.Flip.EVENTS at load)
if ns.Flip and ns.Flip.EVENTS then
    for _, e in ipairs(V.EVENTS) do ns.Flip.EVENTS[#ns.Flip.EVENTS + 1] = e end
end

local function Say(m, ah) F.Say(m, ah) end
local function Money(c) return ns.Money and ns.Money(c) or (tostring(c) .. "c") end
local function Call(...) return F.Call(...) end
local function Name(id) return F.ItemName(id) end

function V:Init(s)
    settings = s
    F = ns.Flip
    settings.vdHold = settings.vdHold or {}   -- itemID -> { qty, cost, sell, sold, name, time }
end

-- What a vendor pays for one (0 = cannot be sold). nil = not loaded yet.
function V.SellPrice(item)
    local r = { Call("C_Item.GetItemInfo", item) }
    if r[1] == nil then
        if type(item) == "number" then Call("C_Item.RequestLoadItemDataByID", item) end
        return nil
    end
    return tonumber(r[11]) or 0
end

local function Limits()
    local m = settings.ahMaxSpend or 0
    local gold = Call("GetMoney") or 0
    if m <= 0 or m > gold then m = gold end
    return { maxSpend = m, minProfit = settings.ahMinProfit or 0, minUnit = settings.ahMinUnit or 0 }
end

---------------------------------------------------------------------------
-- Analysis (pure). listings cheapest first: { price = per item, qty, total?, id? }
-- (id = auctionID: a single auction, bought whole; no id = commodity tier).
---------------------------------------------------------------------------
function V.Analyze(listings, sell, o)
    if not sell or sell <= 0 then return nil end
    local qty, cost, profit, maxPrice = 0, 0, 0, 0
    local pick = {}
    for _, t in ipairs(listings) do
        -- a commodity price where you or an alt sells: the game would buy those, stop
        if t.mine and not t.id then break end
        local q = t.qty
        local total = t.total or t.price * q
        local gain = sell * q - total
        if gain <= 0 or gain < (o.minUnit or 0) * q then
            -- commodities are sorted by price: nothing cheaper follows
            if not t.id then break end
        else
            if (o.maxSpend or 0) > 0 and cost + total > o.maxSpend then
                if t.id then break end
                q = math.floor((o.maxSpend - cost) / t.price)
                total, gain = t.price * q, (sell - t.price) * q
            end
            if q <= 0 then break end
            qty, cost, profit = qty + q, cost + total, profit + gain
            maxPrice = math.max(maxPrice, t.price)
            pick[#pick + 1] = { price = t.price, qty = q, total = total, id = t.id, link = t.link }
        end
    end
    if qty == 0 or profit < (o.minProfit or 0) then return nil end
    return { qty = qty, cost = cost, profit = profit, sell = sell, maxPrice = maxPrice, pick = pick,
        resale = sell, pct = cost > 0 and profit * 100 / cost or 0 }
end

-- Browse results -> items whose lowest price is under the vendor price,
-- biggest gain per item first. Second value: how many still had no price loaded.
function V.Pick(seen, sellFn, o, max)
    local list, pending = {}, 0
    for id, b in pairs(seen) do
        if not (settings.ahIgnore and settings.ahIgnore[id]) then
            local sell = sellFn(id)
            if sell == nil then
                pending = pending + 1
            elseif sell > 0 and b.min and b.min < sell and sell - b.min >= math.max(1, o.minUnit or 0) then
                list[#list + 1] = { id = id, key = b.key, gain = sell - b.min }
            end
        end
    end
    table.sort(list, function(a, b) return a.gain > b.gain end)
    for i = #list, (max or MAX_SEARCH) + 1, -1 do list[i] = nil end
    return list, pending
end

local function Evaluate(id)
    local f = found[id]
    if not f or (settings.ahIgnore and settings.ahIgnore[id]) then return nil end
    local r = V.Analyze(f.listings, f.sell, Limits())
    if r then r.itemID, r.name, r.commodity = id, Name(id), f.commodity end
    f.r = r
    return r
end

function V:Reevaluate()
    for id in pairs(found) do Evaluate(id) end
end

---------------------------------------------------------------------------
-- Search: browse the whole AH, then each candidate.
---------------------------------------------------------------------------
local function Sorts()
    if Enum and Enum.AuctionHouseSortOrder then
        return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
    end
    return {}
end

local Next
local function SearchOne(id, key)
    key = key or (found[id] and found[id].key) or Call("C_AuctionHouse.MakeItemKey", id)
    if not key then return false end
    searching = { id = id, key = key }
    Call("C_AuctionHouse.SendSearchQuery", key, Sorts(), false)
    local s = searching
    C_Timer.After(TIMEOUT, function() if searching == s then searching = nil; Next() end end)
    return true
end

Next = function()
    if quote and #queue > 0 then
        C_Timer.After(0.5, Next)   -- a purchase is being confirmed: wait
        return
    end
    local c = table.remove(queue, 1)
    if c then
        SearchOne(c.id, c.key)
    elseif scan and scan.phase == "search" then
        local n = 0
        for _, f in pairs(found) do if f.r then n = n + 1 end end
        Say(L.VD_DONE:format(scan.n or 0, n))
        scan = nil
    end
    F:Render()
end

local function Picked()
    if not scan or scan.phase ~= "browse" then return end
    local list, pending = V.Pick(scan.seen, V.SellPrice, Limits())
    -- vendor prices of items never seen are loaded by the game: give it a moment once
    if pending > 0 and not scan.waited then
        scan.waited = true
        C_Timer.After(2, Picked)
        return
    end
    scan.phase = "search"
    scan.n = #list
    wipe(queue)
    for _, c in ipairs(list) do queue[#queue + 1] = c end
    local items = 0
    for _ in pairs(scan.seen) do items = items + 1 end
    Say(L.VD_FOUND:format(items, #list))
    Next()
end

local function ReadBrowse()
    local res = Call("C_AuctionHouse.GetBrowseResults")
    if type(res) == "table" then
        for _, r in ipairs(res) do
            local id = r.itemKey and r.itemKey.itemID
            if id and r.minPrice and r.minPrice > 0 then
                local b = scan.seen[id]
                if not b or r.minPrice < b.min then
                    scan.seen[id] = { min = r.minPrice, qty = r.totalQuantity or 0, key = r.itemKey }
                end
            end
        end
    end
    F:Render()
    if Call("C_AuctionHouse.HasFullBrowseResults") then
        Picked()
    else
        Call("C_AuctionHouse.RequestMoreBrowseResults")
    end
end

function V:Scan()
    if scan then return end
    if not (C_AuctionHouse and C_AuctionHouse.SendBrowseQuery) then return end
    scan = { phase = "browse", seen = {} }
    local my = scan
    Call("C_AuctionHouse.SendBrowseQuery", { searchString = "", sorts = Sorts(), filters = {}, itemClassFilters = {} })
    C_Timer.After(BROWSE_WAIT, function() if scan == my and scan.phase == "browse" then Picked() end end)
    F:Render()
end

function V:Busy() return scan ~= nil end

function V:Stop()
    scan, searching = nil, nil
    wipe(queue)
end

function V:Status()
    if not scan then
        local n = 0
        for _, f in pairs(found) do if f.r then n = n + 1 end end
        return L.VD_STATUS:format(n)
    end
    if scan.phase == "browse" then
        local n = 0
        for _ in pairs(scan.seen) do n = n + 1 end
        return L.VD_BROWSE:format(n)
    end
    return L.VD_SEARCH:format((scan.n or 0) - #queue, scan.n or 0)
end

local function ReadCommodity(id)
    local list = {}
    local n = Call("C_AuctionHouse.GetNumCommoditySearchResults", id) or 0
    for i = 1, n do
        local r = Call("C_AuctionHouse.GetCommoditySearchResultInfo", id, i)
        if type(r) == "table" and r.unitPrice then
            local q, mine, owners = F.CommodityLine(r)   -- never your own / your alts'
            if q > 0 or mine then list[#list + 1] = { price = r.unitPrice, qty = q, mine = mine, sellers = owners } end
        end
    end
    table.sort(list, function(a, b) return a.price < b.price end)
    return list
end

-- A single auction (gear etc.) of yours or an alt's: the game flags this
-- account's auctions and gives the seller names.
function V.IsMineAuction(r)
    if r.containsOwnerItem or r.containsAccountItem then return true end
    for _, o in ipairs(type(r.owners) == "table" and r.owners or {}) do
        if ns.Store:IsMyChar(o) then return true end
    end
    return false
end

local function ReadItems(key)
    local list = {}
    local n = Call("C_AuctionHouse.GetNumItemSearchResults", key) or 0
    for i = 1, n do
        local r = Call("C_AuctionHouse.GetItemSearchResultInfo", key, i)
        if type(r) == "table" and r.auctionID and (r.buyoutAmount or 0) > 0 and not V.IsMineAuction(r) then
            local q = math.max(1, r.quantity or 1)
            list[#list + 1] = { price = math.floor(r.buyoutAmount / q), total = r.buyoutAmount, qty = q,
                id = r.auctionID, link = r.itemLink, seller = type(r.owners) == "table" and r.owners[1] or nil }
        end
    end
    table.sort(list, function(a, b) return a.price < b.price end)
    return list
end

-- Search answered: keep the listings, evaluate, tell when it was a refresh.
local function Got(id, key, listings, commodity)
    local sell = V.SellPrice(id) or (found[id] and found[id].sell)
    found[id] = { listings = listings, sell = sell, commodity = commodity, key = key, at = GetTime() }
    local r = Evaluate(id)
    if r and F.Cheer then F:Cheer() end
    if V.refreshing == id then
        V.refreshing = nil
        if r then
            Say(L.VD_REFRESHED:format(Name(id), r.qty, Money(r.maxPrice), Money(r.sell), Money(r.profit)))
        else
            Say(L.VD_GONE:format(Name(id)))
        end
    end
    if searching and searching.id == id then
        searching = nil
        C_Timer.After(0.3, Next)
    end
    F:Render()
end

---------------------------------------------------------------------------
-- Buy (the player confirms every purchase).
---------------------------------------------------------------------------
local function Record(id, qty, paid, sell)
    ns.Store:Add({
        type = "ah_buy", with = L.AH_NAME, vendor = true,
        char = Call("UnitName", "player"), realm = Call("GetRealmName"), faction = Call("UnitFactionGroup", "player"),
        zone = Call("GetRealZoneText"),
        gave = {}, gaveMoney = paid,
        got = { { item = id, name = Name(id), n = qty } }, gotMoney = 0,
    })
    local h = settings.vdHold[id] or { qty = 0, cost = 0, sold = 0 }
    h.qty, h.cost, h.sell, h.time = h.qty + qty, h.cost + paid, sell, time()
    if not (h.name and not h.name:find("^item:")) then h.name = Name(id) end
    settings.vdHold[id] = h
    Say(L.VD_BOUGHT:format(qty, Name(id), Money(paid), Money(sell * qty)), true)
end

function V:Buy(e)
    if quote then return end
    local id = e.itemID
    local f = found[id]
    if not f or not f.r then return end
    -- listings change all the time: search again first when old; a second click buys
    if not f.at or GetTime() - f.at > FRESH then
        V.refreshing = id
        SearchOne(id)
        Say(L.AH_REFRESH:format(Name(id)))
        return
    end
    local r = f.r
    if f.commodity then
        -- never up to a price where you or an alt sells (the game buys the cheapest units)
        if r.qty > (F.SafeQty(f.listings)) then
            Say(L.AH_MINE_STOP:format(Name(id)))
            return
        end
        quote = { itemID = id, qty = r.qty, r = r, commodity = true }
        Call("C_AuctionHouse.StartCommoditiesPurchase", id, r.qty)
        F:Render()
        return
    end
    -- one auction at a time: the cheapest that still pays
    local a = r.pick[1]
    local sell = a.link and V.SellPrice(a.link) or r.sell
    local profit = sell * a.qty - a.total
    quote = { itemID = id, qty = a.qty, r = r, auctionID = a.id, total = a.total, sell = sell }
    local gold = Call("GetMoney") or 0
    F:Confirm({
        title = L.AH_BUY_TITLE, itemID = id, qty = a.qty, okText = L.AH_BUY,
        spend = Money(a.total), spendLow = gold < a.total,
        rows = {
            { L.AH_ROW_TOTAL, Money(a.total) },
            { L.VD_ROW_VENDOR, L.AH_ROW_EACH:format(Money(sell * a.qty), Money(sell)) },
            { L.VD_ROW_PROFIT, Money(profit), { 0.25, 1, 0.25 } },
            { L.AH_ROW_GOLD_AFTER, Money(math.max(0, gold - a.total)) },
            F.SellersRow(nil, a.seller),
        },
        note = #r.pick > 1 and L.VD_MORE_AUCTIONS:format(#r.pick - 1) or nil,
    }, nil, function()
        Call("C_AuctionHouse.PlaceBid", a.id, a.total)
        -- no answer (refused by the game?): give the button back
        local q = quote
        C_Timer.After(6, function()
            if quote == q then quote = nil; Say(L.VD_NO_REPLY); F:Render() end
        end)
    end, function() quote = nil; F:Render() end)
    F:Render()
end

-- The game's quote for a commodity: still worth it at the vendor?
local function AskCommodity(unit, total)
    local q = quote
    q.unit, q.total = unit, total
    local sell = q.r.sell
    local profit = sell * q.qty - total
    if profit <= 0 or profit < (settings.ahMinProfit or 0) then
        Call("C_AuctionHouse.CancelCommoditiesPurchase")
        quote = nil
        Say(L.VD_NOPROFIT:format(Name(q.itemID), Money(total), Money(sell * q.qty)))
        F:Render()
        return
    end
    local gold = Call("GetMoney") or 0
    local listings = found[q.itemID] and found[q.itemID].listings
    F:Confirm({
        title = L.AH_BUY_TITLE, itemID = q.itemID, qty = q.qty, okText = L.AH_BUY,
        spend = Money(total), spendLow = gold < total,
        rows = {
            { L.AH_ROW_TOTAL, L.AH_ROW_EACH:format(Money(total), Money(unit)) },
            { L.VD_ROW_VENDOR, L.AH_ROW_EACH:format(Money(sell * q.qty), Money(sell)) },
            { L.VD_ROW_PROFIT, Money(profit), { 0.25, 1, 0.25 } },
            { L.AH_ROW_GOLD_AFTER, Money(math.max(0, gold - total)) },
            F.SellersRow(F.SellersFor(listings, q.qty)),
        },
        note = total > q.r.cost and L.AH_PRICE_UP:format(Money(q.r.cost)) or nil,
    }, nil, function()
        Call("C_AuctionHouse.ConfirmCommoditiesPurchase", q.itemID, q.qty)
    end, function()
        Call("C_AuctionHouse.CancelCommoditiesPurchase")
        quote = nil
        F:Render()
    end)
end

local function Bought()
    local q = quote
    quote = nil
    if not q then return end
    Record(q.itemID, q.qty, q.total or q.r.cost, q.sell or q.r.sell)
    -- what is left on the AH for it
    C_Timer.After(1, function() if not searching then SearchOne(q.itemID) end end)
    F:Render()
end

---------------------------------------------------------------------------
-- Selling at a merchant.
---------------------------------------------------------------------------
local function BagSlots(id)
    local out = {}
    local last = math.max(NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4, 5)
    for bag = 0, last do
        local n = Call("C_Container.GetContainerNumSlots", bag) or 0
        for slot = 1, n do
            local info = Call("C_Container.GetContainerItemInfo", bag, slot)
            if type(info) == "table" and info.itemID == id and not info.isLocked then
                out[#out + 1] = { bag = bag, slot = slot, n = info.stackCount or 1 }
            end
        end
    end
    table.sort(out, function(a, b) return a.n < b.n end)
    return out
end

-- Stacks to sell per item: only stacks that fit in what is left of the
-- purchase (a stack merged with your own items is left alone).
function V:SellPlan()
    local plan, items, money = {}, 0, 0
    for id, h in pairs(settings.vdHold) do
        local left = h.qty - (h.sold or 0)
        for _, s in ipairs(BagSlots(id)) do
            if s.n <= left then
                plan[#plan + 1] = { id = id, bag = s.bag, slot = s.slot, n = s.n, sell = h.sell or 0 }
                left = left - s.n
                items, money = items + s.n, money + s.n * (h.sell or 0)
            end
        end
    end
    return plan, items, money
end

function V:SellAll()
    local plan, items, money = V:SellPlan()
    if items == 0 then return end
    local paid, byItem = 0, {}
    for _, p in ipairs(plan) do
        Call("C_Container.UseContainerItem", p.bag, p.slot)
        local h = settings.vdHold[p.id]
        local per = h.qty > 0 and h.cost / h.qty or 0
        paid = paid + per * p.n
        h.sold = (h.sold or 0) + p.n
        byItem[p.id] = (byItem[p.id] or 0) + p.n
    end
    local gave = {}
    for id, n in pairs(byItem) do
        gave[#gave + 1] = { item = id, name = settings.vdHold[id].name or Name(id), n = n }
        local h = settings.vdHold[id]
        if h.sold >= h.qty then settings.vdHold[id] = nil end
    end
    ns.Store:Add({
        type = "vendor_sale", with = L.VD_NPC,
        char = Call("UnitName", "player"), realm = Call("GetRealmName"), faction = Call("UnitFactionGroup", "player"),
        zone = Call("GetRealZoneText"),
        gave = gave, gaveMoney = 0, got = {}, gotMoney = money,
    })
    Say(L.VD_SOLD:format(items, Money(money), Money(money - math.floor(paid + 0.5))), true)
    V:UpdateSellButton()
    F:Render()
end

local sellBtn
function V:UpdateSellButton()
    local open = MerchantFrame and MerchantFrame:IsShown()
    if not open then if sellBtn then sellBtn:Hide() end return end
    local _, items, money = V:SellPlan()
    if items == 0 then if sellBtn then sellBtn:Hide() end return end
    if not sellBtn then
        sellBtn = CreateFrame("Button", "MilkshaksonTraderVendorSell", MerchantFrame, "UIPanelButtonTemplate")
        sellBtn:SetSize(200, 22)
        sellBtn:SetPoint("TOPLEFT", MerchantFrame, "BOTTOMLEFT", 0, -2)
        sellBtn:SetScript("OnClick", function() V:SellAll() end)
        sellBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(L.VD_SELL_TIP, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        sellBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        if ns.Theme then ns.Theme:Skin(sellBtn, "tree") end
    end
    sellBtn:SetText(L.VD_SELL:format(items, Money(money)))
    sellBtn:Show()
end

function V:HoldRemove(id)
    if not settings.vdHold[id] then return end
    settings.vdHold[id] = nil
    Say(L.AH_HOLD_DROPPED:format(Name(id)))
    F:Render()
end

---------------------------------------------------------------------------
-- Panel tab "Vendor": what you bought (to sell at a merchant), then the finds.
---------------------------------------------------------------------------
function V:Entries(out)
    for id, h in pairs(settings.vdHold) do out[#out + 1] = { kind = "vhold", itemID = id, h = h } end
    table.sort(out, function(a, b) return (a.h.time or 0) > (b.h.time or 0) end)
    local list = {}
    for id, f in pairs(found) do
        if f.r and not (settings.ahIgnore and settings.ahIgnore[id]) then
            list[#list + 1] = { kind = "vendor", itemID = id, r = f.r }
        end
    end
    table.sort(list, function(a, b) return a.r.profit > b.r.profit end)
    for _, e in ipairs(list) do out[#out + 1] = e end
    return out
end

function V:Row(row, e)
    if e.kind == "vhold" then
        local h = e.h
        local nm = Name(e.itemID)
        if nm:find("^item:") and h.name then nm = h.name end
        row.name:SetText(nm)
        local left = h.qty - (h.sold or 0)
        local bag = Call("C_Item.GetItemCount", e.itemID) or 0
        row.line:SetText(L.VD_HOLD_LINE:format(left, Money(h.sell or 0), Money(left * (h.sell or 0)))
            .. " - " .. (bag > 0 and L.VD_IN_BAGS:format(bag) or L.VD_IN_MAIL))
        row.btn:Hide()
        return
    end
    local r = e.r
    row.name:SetText(Name(e.itemID))
    if r.commodity then
        row.line:SetText(L.VD_LINE:format(r.qty, Money(r.maxPrice), Money(r.sell), Money(r.profit)))
    else
        row.line:SetText(L.VD_LINE_ITEM:format(#r.pick, Money(r.pick[1].total), Money(r.sell * r.pick[1].qty), Money(r.profit)))
    end
    row.btn:SetText(L.AH_BUY)
    row.btn:SetEnabled(not quote)
end

function V:Tooltip(e)
    local f = found[e.itemID]
    local sell = (f and f.sell) or (e.h and e.h.sell) or V.SellPrice(e.itemID)
    if not sell then return end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(L.VD_TIP_VENDOR, Money(sell), 1, 0.82, 0, 1, 1, 1)
    if f and f.r then
        GameTooltip:AddDoubleLine(L.AH_TIP_COST, Money(f.r.cost), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.VD_TIP_GETS, Money(f.r.sell * f.r.qty), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.AH_TIP_PROFIT, Money(f.r.profit), 1, 0.82, 0, 0.25, 1, 0.25)
    end
end

function V:Found() return found end
function V:Quote() return quote end

---------------------------------------------------------------------------
-- Events: true = handled here (Flip skips it).
---------------------------------------------------------------------------
function V:OnEvent(event, ...)
    if not settings then return false end
    if event == "AUCTION_HOUSE_CLOSED" then
        scan, searching, quote = nil, nil, nil
        wipe(queue)
        return false
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        if scan and scan.phase == "browse" then ReadBrowse(); return true end
    elseif event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
        if scan and scan.phase == "browse" then return true end
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        local id = ...
        local mine = (searching and searching.id == id) or V.refreshing == id
        if mine then Got(id, searching and searching.key, ReadCommodity(id), true) end
        return false   -- Flip keeps its price ladder too
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        local key = ...
        local id = type(key) == "table" and key.itemID
        if id and ((searching and searching.id == id) or V.refreshing == id) then
            Got(id, key, ReadItems(key), false)
            return true
        end
    elseif event == "COMMODITY_PRICE_UPDATED" then
        if quote and quote.commodity then AskCommodity(...); return true end
    elseif event == "COMMODITY_PRICE_UNAVAILABLE" or event == "COMMODITY_PURCHASE_FAILED" then
        if quote and quote.commodity then
            quote = nil
            Say(event == "COMMODITY_PURCHASE_FAILED" and L.AH_BUY_FAILED or L.AH_UNAVAILABLE)
            F:Render()
            return true
        end
    elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
        if quote and quote.commodity then Bought(); return true end
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        local auctionID = ...
        if quote and quote.auctionID and (auctionID == nil or auctionID == quote.auctionID) then
            Bought()
            return true
        end
    elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
        if quote and quote.auctionID then
            local id = quote.itemID
            quote = nil
            Say(L.AH_BUY_FAILED)
            SearchOne(id)
            F:Render()
            return true
        end
    elseif event == "MERCHANT_SHOW" or event == "BAG_UPDATE_DELAYED" then
        V:UpdateSellButton()
        return false
    elseif event == "MERCHANT_CLOSED" then
        if sellBtn then sellBtn:Hide() end
    end
    return false
end
