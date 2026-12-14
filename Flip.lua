-- Auction House flips: buy the cheap tiers of a stackable item and resell just
-- under the next tier, net of the AH cut and the deposit. Suggestions only:
-- every purchase and every posting is confirmed by the player (Confirm button).
--
-- Data comes from the game alone: C_AuctionHouse full scan (ReplicateItems,
-- throttled by the game) or price searches of a watch list, the deposit from
-- CalculateCommodityDeposit, the real cut from the "auction successful" mails
-- (GetInboxInvoiceInfo). Purchases and sales are saved as Trader records
-- (type ah_buy / ah_sale) so the history shows the real profit.
local _, ns = ...
local L = ns.L
local F = {}
ns.Flip = F

local PREFIX = "|cff33ff99[Trader]|r "
local SCAN_COOLDOWN = 15 * 60
local CHUNK = 500
local TOP = 50
local ROWS = 10              -- row frames (tall rows + group headers that fit in the box)
local QualityColor
local MARKET_SEARCH = 30   -- top traded items searched by "Search traded"
local ROW_H = 42
local HOLD_H = 68           -- rows: name, description, then a line of action buttons
local GROUP_H = 22          -- group header rows ("Group by: type")
local BOX_ROOM = 346        -- list box height inside its padding (PH + TOP_Y + 6 - FOOT - 8)
local FOOT = 66             -- under the list box: Show / rows line, Sort / Group line, message
local PW, PH = 530, 594
local TOP_Y = -180          -- first row
local LIMIT_X = 140         -- money boxes of the two limits (from the labels' left)
local QUICK_DROP = 0.2      -- quick scan: candidates listed 20% under their usual price
local QUICK_MAX = 40        -- quick scan: items searched one by one
local PRICE_MAX = 6000      -- remembered usual prices

F.DEFAULTS = {
    ahPanel = true,       -- panel beside the Auction House
    ahCut = 5,            -- % taken from a sale until learned from a sale mail
    ahMinProfit = 100,    -- copper
    ahMinPct = 10,        -- % of the money spent
    ahMinUnit = 0,        -- copper of profit per item bought (0 = off)
    ahBulkQty = 20,       -- warn when buying this many units or more (0 = off) ...
    ahBulkUnit = 10000,   -- ... at this unit price or less (copper): cheap stacks may never sell
    ahOnlyFlips = false,  -- Popular / My list: show only what you can flip now
    ahGroup = "none",     -- list rows grouped: "none" | "type" (the game's item type / subtype)
    ahDuration = 1,       -- 1/2/3 = shortest/middle/longest
    ahMaxSpend = 0,       -- copper, 0 = all the gold on the character ("Spend now" box)
    ahLastScan = 0,
}

F.EVENTS = {
    "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
    "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_AUCTION_CREATED",
    "MAIL_INBOX_UPDATE", "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "GET_ITEM_INFO_RECEIVED",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "ITEM_KEY_ITEM_INFO_RECEIVED",
    "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR", "UI_ERROR_MESSAGE",
    -- sale -> mail tracking (diagnostic): "a buyer has been found" and the AH notifications
    "CHAT_MSG_SYSTEM", "AUCTION_HOUSE_SHOW_NOTIFICATION", "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION",
}

local settings
local quick                      -- quick scan state
local browse = { text = nil, ids = {} }   -- AH name search for the search list
local panelTab = "scan"          -- "scan" (whole AH) or "list" (my search list)
local ladders, names = {}, {}
local ladderAt = {}              -- itemID -> GetTime() of the last price search (fresh prices)
local FRESH = 60                 -- seconds a search stays fresh for buying
local results = {}
local scanning, quote, posting
local searchQueue, searching = {}, nil
local batch                      -- a list of items is being searched (not a single check)
local rows, offset, entries = {}, 0, {}
local confirm
local watchFrame

-- Messages go to the chat AND to the bottom line of the AH panel: with a chat
-- replacement (e.g. Milkshakson-Phone) the game's chat window is hidden.
local panel
local function Say(msg, ah)
    if ah and ns.AuctionSay then ns.AuctionSay(msg)
    elseif ns.Say then ns.Say(msg) else print(PREFIX .. msg) end
    if panel and panel.msg then
        panel.msg:SetText(msg)
        panel.msgAt = GetTime()
        local at = panel.msgAt
        C_Timer.After(20, function() if panel.msgAt == at then panel.msg:SetText("") end end)
    end
end

local function Money(c) return ns.Money and ns.Money(c) or (tostring(c) .. "c") end
local function Fn(path)
    local v = _G
    for part in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        v = v[part]
    end
    if type(v) == "function" then return v end
end
local function Call(path, ...)
    local f = Fn(path)
    if not f then return nil end
    local r = { pcall(f, ...) }
    if not r[1] then return nil end
    return unpack(r, 2, table.maxn and table.maxn(r) or #r)
end
F.Say, F.Call = Say, Call

function F:Init(s)
    settings = s
    for k, v in pairs(F.DEFAULTS) do
        if settings[k] == nil then settings[k] = v end
    end
    settings.ahWatch = settings.ahWatch or { 2589 }
    settings.ahHold = settings.ahHold or {}
    settings.ahIgnore = settings.ahIgnore or {}   -- itemID -> { name, t }: never suggested again
    settings.ahMailSeen = settings.ahMailSeen or {}
    settings.ahKeep = settings.ahKeep or {}       -- itemID -> { name, t, qty, cost, from }: "To use" tab, never sold
    settings.ahSort = settings.ahSort or {}       -- tab -> sort key ("default", "name", "profit", "price", "qty", "recent")
    settings.ahPrice = settings.ahPrice or {}     -- itemID -> { p = usual price (qty-weighted median), t = time }
    if ns.Vendor then ns.Vendor:Init(s) end
    F:HookLinks()
end

-- Shift+click on an item (bags, chat, anywhere the game links items) while
-- "My search list" is open: the item goes into its box, as it would into the
-- chat; Enter / Add puts it on the list. The chat keeps it when you are typing there.
local hooked
function F:HookLinks()
    if hooked or not (hooksecurefunc and HandleModifiedItemClick) then return end
    hooked = true
    hooksecurefunc("HandleModifiedItemClick", function(link) F:LinkToList(link) end)
end

function F:Cut() return (settings.ahCutLearned or settings.ahCut or 5) / 100 end

-- Many cheap units: the scan only sees what is listed, never what sells, and a
-- big cheap stack may sit unsold. True when qty and unit price cross the
-- player's limits (Options); the purchase is still the player's call.
function F.IsBulk(qty, unit, s)
    s = s or settings or {}
    local n, p = s.ahBulkQty or 0, s.ahBulkUnit or 0
    return n > 0 and (qty or 0) >= n and (unit or 0) <= p
end
local function BulkTag(r)
    if r and F.IsBulk(r.qty, math.floor(r.cost / math.max(1, r.qty))) then
        return "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:0|t "
    end
    return ""
end

---------------------------------------------------------------------------
-- Analysis (pure): ladder = { {price=, qty=}, ... } cheapest first.
-- Buys tiers 1..k and resells 1c under tier k+1; returns the best k.
---------------------------------------------------------------------------
function F.Analyze(ladder, o)
    local best
    local q, cost = 0, 0
    for k = 1, #ladder - 1 do
        local t = ladder[k]
        -- a price where you or an alt sells: the game would buy those too, so stop below it
        if t.mine then break end
        q, cost = q + t.qty, cost + t.price * t.qty
        if (o.maxSpend or 0) > 0 and cost > o.maxSpend then break end
        local resale = ladder[k + 1].price - 1
        -- The price we undercut must be a real market price: enough units listed
        -- near it (within +50%), at least a quarter of what we would buy.
        -- A single overpriced listing above a cheap wall is not.
        local need = math.max(1, math.ceil(q * (o.depth or 0.25)))
        local have, lim = 0, ladder[k + 1].price * 1.5
        for j = k + 1, #ladder do
            if ladder[j].price > lim then break end
            have = have + ladder[j].qty
            if have >= need then break end
        end
        if resale > t.price and have >= need then
            local net = math.floor(q * resale * (1 - o.cut))
            if net - cost >= (o.minProfit or 0) then
                local dep = o.deposit and o.deposit(q) or 0
                local profit = net - cost - dep
                if profit >= (o.minProfit or 0) and profit * 100 >= (o.minPct or 0) * cost
                    and profit >= (o.minUnit or 0) * q
                    and (not best or profit > best.profit) then
                    best = { qty = q, cost = cost, maxPrice = t.price, tiers = k, resale = resale,
                        net = net, deposit = dep, profit = profit, pct = cost > 0 and profit * 100 / cost or 0 }
                end
            end
        end
    end
    return best
end

local function DepositFn(itemID)
    local per
    return function(q)
        if per == nil then
            local v = Call("C_AuctionHouse.CalculateCommodityDeposit", itemID, settings.ahDuration, 100)
            per = type(v) == "number" and v / 100 or 0
        end
        return math.ceil(per * q)
    end
end

local function MaxSpend()
    local m = settings.ahMaxSpend or 0
    local gold = Call("GetMoney") or 0
    if m <= 0 or m > gold then m = gold end
    return m
end

local function Options(itemID)
    return { cut = F:Cut(), minProfit = settings.ahMinProfit, minPct = settings.ahMinPct, minUnit = settings.ahMinUnit,
        maxSpend = MaxSpend(), deposit = DepositFn(itemID) }
end

local function NonEmpty(v) if type(v) == "string" and v ~= "" then return v end end

-- Item names: the game gives "" (not nil) for items it has not loaded yet;
-- ask it to load them and show the name when GET_ITEM_INFO_RECEIVED arrives.
local function ItemName(itemID)
    local n = NonEmpty(names[itemID]) or NonEmpty(Call("C_Item.GetItemNameByID", itemID))
        or NonEmpty(Call("C_Item.GetItemInfo", itemID))
    if n then names[itemID] = n; return n end
    Call("C_Item.RequestLoadItemDataByID", itemID)
    return "item:" .. itemID
end
F.ItemName = ItemName

local function Evaluate(itemID)
    local ladder = ladders[itemID]
    if not ladder or #ladder < 2 then return nil end
    if settings.ahIgnore[itemID] then return nil end
    -- (search-list membership is shown in the panel, not used here)
    local r = F.Analyze(ladder, Options(itemID))
    if r then r.itemID, r.name = itemID, ItemName(itemID) end
    return r
end

local function Sort()
    table.sort(results, function(a, b) return a.profit > b.profit end)
    for i = #results, TOP + 1, -1 do results[i] = nil end
end

-- Budget or gold changed: evaluate every known price ladder again.
function F:Reevaluate()
    if ns.Vendor then ns.Vendor:Reevaluate() end
    wipe(results)
    for itemID in pairs(ladders) do
        local r = Evaluate(itemID)
        if r then results[#results + 1] = r end
    end
    Sort()
    F:Render()
end

function F:SetBudget(copper)
    settings.ahMaxSpend = math.max(0, copper or 0)
    F:Reevaluate()
end

local function UpdateItem(itemID)
    for i = #results, 1, -1 do
        if results[i].itemID == itemID then table.remove(results, i) end
    end
    local r = Evaluate(itemID)
    if r then
        results[#results + 1] = r
        F:Cheer()
    end
    Sort()
end

function F:Cheer()
    if panel and panel.goblin and panel.goblin.Cheer and panel.goblin:IsShown() then panel.goblin:Cheer() end
end

function F:Results() return results end
function F:Ladder(itemID) return ladders[itemID] end

-- Usual price of an item = quantity-weighted median of its listings,
-- remembered from full scans and searches (the quick scan compares to it).
local function Remember(itemID, ladder)
    local total = 0
    for _, t in ipairs(ladder) do total = total + t.qty end
    if total <= 0 then return end
    local half, acc = total / 2, 0
    for _, t in ipairs(ladder) do
        acc = acc + t.qty
        if acc >= half then
            settings.ahPrice[itemID] = { p = t.price, t = time() }
            break
        end
    end
end
F.Remember = Remember

local function PrunePrices()
    local list = {}
    for id, v in pairs(settings.ahPrice) do list[#list + 1] = { id = id, t = v.t or 0 } end
    if #list <= PRICE_MAX then return end
    table.sort(list, function(a, b) return a.t < b.t end)
    for i = 1, #list - PRICE_MAX do settings.ahPrice[list[i].id] = nil end
end

-- prices[unit] = qty; mineAt[unit] = true when one of your characters sells at
-- that price; sellers[unit] = how many sellers (the game gives a count, no names)
local function BuildLadder(prices, mineAt, sellers)
    local ladder = {}
    for price, qty in pairs(prices) do
        if qty > 0 or (mineAt and mineAt[price]) then   -- (your own price stays, as a wall)
            ladder[#ladder + 1] = { price = price, qty = qty, mine = mineAt and mineAt[price] or nil,
                sellers = sellers and sellers[price] or nil }
        end
    end
    table.sort(ladder, function(a, b) return a.price < b.price end)
    return ladder
end

---------------------------------------------------------------------------
-- Price search of one item (and of the watch list, one at a time).
---------------------------------------------------------------------------
local function Sorts()
    if Enum and Enum.AuctionHouseSortOrder then
        return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
    end
    return {}
end

function F:Search(itemID)
    local key = Call("C_AuctionHouse.MakeItemKey", itemID)
    if not key then return false end
    searching = itemID
    Call("C_AuctionHouse.SendSearchQuery", key, Sorts(), false)
    return true
end

local NextSearch
local function SearchWithTimeout(id)
    F:Search(id)
    C_Timer.After(4, function() if searching == id then NextSearch() end end)   -- no answer (not a commodity?)
end

NextSearch = function()
    -- a purchase is being confirmed: wait (one waiter at a time), then go on
    if quote and #searchQueue > 0 then
        if not F.waitQ then
            F.waitQ = true
            C_Timer.After(0.5, function() F.waitQ = nil; NextSearch() end)
        end
        return
    end
    local id = table.remove(searchQueue, 1)
    if id then
        SearchWithTimeout(id)
    else
        searching, batch = nil, nil
        if quick and quick.phase == "search" then
            Say(L.AH_QUICK_DONE:format(quick.n or 0, #results))
            quick = nil
        end
    end
    F:Render()
end

-- Prices of the steadiest traded items (Auctionator history): bargains among them.
function F:SearchMarket()
    local rank = ns.Market and ns.Market:Rank(true)
    if not rank then Say(L.AH_MKT_NEED); return end
    panelTab = "market"
    wipe(searchQueue)
    local n = 0
    for _, m in ipairs(rank) do
        if not settings.ahIgnore[m.id] and n < MARKET_SEARCH then
            searchQueue[#searchQueue + 1] = m.id
            n = n + 1
        end
    end
    Say(L.AH_MKT_SEARCHING:format(n))
    batch = true
    NextSearch()
end

-- Stops what is running (searches, bargain search, full-scan reading).
function F:Stop()
    wipe(searchQueue)
    searching, quick, scanning, batch = nil, nil, nil, nil
    if ns.Vendor then ns.Vendor:Stop() end
    Say(L.AH_STOPPED)
    F:Render()
end

-- (a single price check - Buy refresh, "Check" - does not hide the panel)
function F:Busy()
    return (scanning or quick or (batch and searching) or (ns.Vendor and ns.Vendor:Busy())) and true or false
end

function F:SearchWatch()
    panelTab = "list"
    wipe(searchQueue)
    for _, id in ipairs(settings.ahWatch) do searchQueue[#searchQueue + 1] = id end
    for id in pairs(settings.ahHold) do searchQueue[#searchQueue + 1] = id end
    batch = true
    NextSearch()
end

-- One commodity search line: units you can buy, and whether one of your
-- characters sells in it. The game gives no seller names for commodities, only
-- numOwnerItems (this character), containsOwnerItem / containsAccountItem
-- (any character of this account) and totalNumberOfOwners.
function F.CommodityLine(r)
    local q = (r.quantity or 0) - (r.numOwnerItems or 0)   -- this character's units: never bought
    -- another character of the account sells here (a line that is all this
    -- character's is just left out; mixed lines count as a wall, to be safe)
    local mine = (r.containsAccountItem and not (r.containsOwnerItem and q <= 0)) and true or nil
    return q, mine, r.totalNumberOfOwners
end

local function ReadSearch(itemID)
    local prices, mineAt, sellers = {}, {}, {}
    local n = Call("C_AuctionHouse.GetNumCommoditySearchResults", itemID) or 0
    for i = 1, n do
        local r = Call("C_AuctionHouse.GetCommoditySearchResultInfo", itemID, i)
        if type(r) == "table" and r.unitPrice then
            local q, mine, owners = F.CommodityLine(r)
            prices[r.unitPrice] = (prices[r.unitPrice] or 0) + q
            if mine then mineAt[r.unitPrice] = true end
            if owners then sellers[r.unitPrice] = (sellers[r.unitPrice] or 0) + owners end
        end
    end
    ladders[itemID] = BuildLadder(prices, mineAt, sellers)
    ladderAt[itemID] = GetTime()
    if #ladders[itemID] > 0 then Remember(itemID, ladders[itemID]) end
    UpdateItem(itemID)
end

---------------------------------------------------------------------------
-- Full scan (ReplicateItems): every auction, grouped by item.
---------------------------------------------------------------------------
function F:ScanLeft()
    return math.max(0, (settings.ahLastScan or 0) + SCAN_COOLDOWN - time())
end

function F:Scan()
    if scanning then return end
    local left = F:ScanLeft()
    if left > 0 then
        Say(L.AH_SCAN_WAIT:format(math.ceil(left / 60)))
        return
    end
    if not Fn("C_AuctionHouse.ReplicateItems") then return end
    settings.ahLastScan = time()
    scanning = { phase = "wait" }
    Call("C_AuctionHouse.ReplicateItems")
    F:Render()
end

local function ScanDone()
    local s = scanning
    scanning = nil
    local count, sug = 0, 0
    wipe(results)
    for itemID, it in pairs(s.items) do
        if it.stack then
            names[itemID] = NonEmpty(names[itemID]) or NonEmpty(it.name)
            -- your own prices become (empty) walls in the ladder: nothing is bought from there up
            for p in pairs(it.mine) do if not it.prices[p] then it.prices[p] = 0 end end
            local ladder = BuildLadder(it.prices, it.mine)
            if #ladder >= 1 then Remember(itemID, ladder) end
            if #ladder >= 2 then
                ladders[itemID] = ladder
                count = count + 1
                local r = Evaluate(itemID)
                if r then results[#results + 1] = r; sug = sug + 1 end
            end
        end
    end
    Sort()
    PrunePrices()
    Say(L.AH_SCAN_DONE:format(s.n, count, sug))
    F:Render()
end

local function ScanStep()
    local s = scanning
    if not s then return end
    local last = math.min(s.i + CHUNK, s.n) - 1
    for i = s.i, last do
        local name, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID =
            Call("C_AuctionHouse.GetReplicateItemInfo", i)
        if itemID and buyout and buyout > 0 and count and count > 0 then
            local it = s.items[itemID]
            if not it then it = { name = name, prices = {}, mine = {} }; s.items[itemID] = it end
            local unit = math.floor(buyout / count)
            if owner and owner == s.me then
                -- this character's: left out (the game never sells you your own)
            elseif ns.Store:IsMyChar(owner) then
                it.mine[unit] = true    -- an alt's: not counted, and buying stops below it
            else
                it.prices[unit] = (it.prices[unit] or 0) + count
            end
            if count > 1 then it.stack = true end
        end
    end
    s.i = last + 1
    if s.i < s.n then
        F:Render()
        C_Timer.After(0, ScanStep)
    else
        ScanDone()
    end
end

---------------------------------------------------------------------------
-- Quick scan (no 15 min limit): an empty browse search lists every item with
-- its lowest price; items 20% or more under their remembered usual price
-- (plus your search list) are then searched one by one for the full price
-- ladder. Needs a full scan or searches first to know usual prices.
---------------------------------------------------------------------------
local function QuickPick()
    if not quick or quick.phase ~= "browse" then return end
    quick.phase = "search"
    local cands, known = {}, 0
    for id, b in pairs(quick.seen) do
        local m = settings.ahPrice[id]
        if not (m and m.p) and ns.Market then
            local mean = ns.Market:Mean(id)
            if mean then m = { p = mean } end
        end
        if m and m.p and m.p > 0 and not settings.ahIgnore[id] then
            known = known + 1
            if (b.qty or 0) >= 2 and b.min and b.min <= m.p * (1 - QUICK_DROP) then
                cands[#cands + 1] = { id = id, r = b.min / m.p }
            end
        end
    end
    table.sort(cands, function(a, b) return a.r < b.r end)
    wipe(searchQueue)
    wipe(results)
    local inQueue = {}
    for i = 1, math.min(#cands, QUICK_MAX) do
        searchQueue[#searchQueue + 1] = cands[i].id
        inQueue[cands[i].id] = true
    end
    for _, id in ipairs(settings.ahWatch) do
        if not inQueue[id] then searchQueue[#searchQueue + 1] = id; inQueue[id] = true end
    end
    quick.n = #searchQueue
    local items = 0
    for _ in pairs(quick.seen) do items = items + 1 end
    Say(L.AH_QUICK_FOUND:format(items, known, #cands))
    if known == 0 then Say(L.AH_QUICK_NOHIST) end
    panelTab = "scan"
    NextSearch()
end

local function QuickRead()
    if not quick or quick.phase ~= "browse" then return end
    local res = Call("C_AuctionHouse.GetBrowseResults")
    if type(res) == "table" then
        for _, r in ipairs(res) do
            local id = r.itemKey and r.itemKey.itemID
            if id and r.minPrice then
                local b = quick.seen[id]
                if not b or r.minPrice < b.min then
                    quick.seen[id] = { min = r.minPrice, qty = r.totalQuantity or 0 }
                end
            end
        end
    end
    F:Render()
    if Call("C_AuctionHouse.HasFullBrowseResults") then
        QuickPick()
    else
        Call("C_AuctionHouse.RequestMoreBrowseResults")
    end
end

function F:QuickScan()
    if quick or scanning then return end
    if not Fn("C_AuctionHouse.SendBrowseQuery") then return end
    quick = { phase = "browse", seen = {} }
    browse.text = nil
    Call("C_AuctionHouse.SendBrowseQuery", { searchString = "", sorts = Sorts(), filters = {}, itemClassFilters = {} })
    local my = quick
    C_Timer.After(30, function() if quick == my and quick.phase == "browse" then QuickPick() end end)
    F:Render()
end

function F:QuickState() return quick end

---------------------------------------------------------------------------
-- Buy: the game quotes the real price, the player confirms.
---------------------------------------------------------------------------
local function BagCount(itemID)
    return Call("C_Item.GetItemCount", itemID) or Call("GetItemCount", itemID) or 0
end

-- Biggest unlocked stack of the item in the bags: location + its count.
local function BagLocation(itemID)
    local last = math.max(NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4, 5)   -- 5 = reagent bag
    local bb, bs, bc
    for bag = 0, last do
        local n = Call("C_Container.GetContainerNumSlots", bag) or 0
        for slot = 1, n do
            local info = Call("C_Container.GetContainerItemInfo", bag, slot)
            if type(info) == "table" and info.itemID == itemID and not info.isLocked then
                local c = info.stackCount or 1
                if not bc or c > bc then bb, bs, bc = bag, slot, c end
            end
        end
    end
    if not bb then return nil end
    return ItemLocation and ItemLocation:CreateFromBagAndSlot(bb, bs) or { bag = bb, slot = bs }, bc
end

local function ProfitAt(qty, unit, cost, itemID)
    return math.floor(qty * unit * (1 - F:Cut())) - cost - DepositFn(itemID)(qty)
end

function F:Buy(r)
    if quote then return end
    -- Scans get old fast: other players list and buy. Refresh this item first;
    -- the row shows the new numbers and a second click buys.
    if not ladderAt[r.itemID] or GetTime() - ladderAt[r.itemID] > FRESH then
        F.refreshing = r.itemID
        F:Search(r.itemID)
        Say(L.AH_REFRESH:format(ItemName(r.itemID)))
        return
    end
    -- most units you can pick: the bargain's units (above them the resale price
    -- is gone), and no more than your gold pays for
    local max = math.min(r.qty, (F.SafeQty(ladders[r.itemID])))
    if max <= 0 then
        Say(L.AH_MINE_STOP:format(ItemName(r.itemID)))
        return
    end
    local gold = Call("GetMoney")
    if type(gold) == "number" and ladders[r.itemID] then
        while max > 1 and F.CostFor(ladders[r.itemID], max) > gold do max = max - 1 end
    end
    quote = { itemID = r.itemID, qty = max, want = max, max = max, r = r }
    Call("C_AuctionHouse.StartCommoditiesPurchase", r.itemID, max)
end

-- Cost of the n cheapest units of a ladder (cheapest first).
function F.CostFor(ladder, n)
    local cost, left = 0, n
    for _, t in ipairs(ladder or {}) do
        if left <= 0 then break end
        local take = math.min(left, t.qty)
        cost, left = cost + take * t.price, left - take
    end
    return cost
end

-- Units you can buy before the first price where you or an alt sells
-- (the game buys the cheapest units, so it would take yours from there on).
function F.SafeQty(ladder)
    local n = 0
    for _, t in ipairs(ladder or {}) do
        if t.mine then return n, true end
        n = n + t.qty
    end
    return n, false
end

-- Sellers of the n cheapest units: sum of each price's seller count (a seller
-- listed at two prices counts twice, so it is "up to"); nil when unknown.
function F.SellersFor(ladder, n)
    local s, left, known = 0, n, false
    for _, t in ipairs(ladder or {}) do
        if left <= 0 then break end
        if t.sellers then s, known = s + t.sellers, true end
        left = left - t.qty
    end
    return known and s or nil
end

-- Confirmation row "who sells": a name (single auctions give it) or, for
-- commodities, only how many sellers (the game hides their names).
function F.SellersRow(count, name)
    if name and name ~= "" then return { L.AH_ROW_SELLER, name .. "  " .. L.AH_NOT_MINE, { 0.25, 1, 0.25 } } end
    if count then return { L.AH_ROW_SELLERS, L.AH_SELLERS_N:format(count) .. "  " .. L.AH_NOT_MINE, { 0.25, 1, 0.25 } } end
    return { L.AH_ROW_SELLERS, L.AH_SELLERS_HIDDEN .. "  " .. L.AH_NOT_MINE, { 0.25, 1, 0.25 } }
end

local function Signed(c) return (c < 0 and "-" or "") .. Money(c) end

-- What the purchase window shows for the quote's quantity: the game's price,
-- or (while the game answers for a new quantity) the scanned estimate.
local function BuySpec(q)
    local r, n = q.r, q.want
    local total, est = q.total, false
    if q.wait or n ~= q.qty then
        total, est = F.CostFor(ladders[q.itemID], n), true
    end
    local unit = (not est and q.unit) or math.ceil(total / math.max(1, n))
    local profit = ProfitAt(n, r.resale, total, q.itemID)
    local tl = est and "~" or ""
    local gold = Call("GetMoney") or 0
    local note, scanned = nil, F.CostFor(ladders[q.itemID], n)
    local safe = F.SafeQty(ladders[q.itemID])
    local bulk = F.IsBulk(n, unit)
    if n > safe then note = L.AH_MINE_NOTE
    elseif est then note = L.AH_QUOTING
    elseif profit <= 0 then note = L.AH_QTY_NOPROFIT
    elseif scanned > 0 and total > scanned then note = L.AH_PRICE_UP:format(Money(scanned))
    elseif bulk then note = L.AH_BULK_NOTE
    end
    local rows = {
        { L.AH_ROW_TOTAL, tl .. L.AH_ROW_EACH:format(Money(total), Money(unit)) },
        { L.AH_ROW_RESALE, L.AH_ROW_EACH_ONLY:format(Money(r.resale)) },
        { L.AH_ROW_PROFIT, tl .. Signed(profit), profit > 0 and { 0.25, 1, 0.25 } or { 1, 0.25, 0.25 } },
        { L.AH_ROW_GOLD_AFTER, tl .. Money(math.max(0, gold - total)) },
        F.SellersRow(F.SellersFor(ladders[q.itemID], n)),
    }
    if bulk then
        -- what the game shows about demand: Auctionator's usual listed quantity, when it is there
        local mi = ns.Market and ns.Market:Info(q.itemID)
        local v = mi and L.AH_BULK_ROW_LISTED:format(n, math.floor(mi.qty + 0.5)) or L.AH_BULK_ROW:format(n, Money(unit))
        rows[#rows + 1] = { L.AH_ROW_BULK, v, { 1, 0.82, 0 } }
    else
        -- kept empty: the window is laid out once, and the quantity can cross the limit later
        rows[#rows + 1] = { "", "" }
    end
    return {
        title = L.AH_BUY_TITLE, itemID = q.itemID, qty = n, okText = L.AH_BUY,
        head = L.AH_BUY_HEAD:format(n, tl .. Money(total)),
        spend = tl .. Money(total), spendLow = gold < total,
        rows = rows, bulk = bulk,
        note = note, okOff = est or profit <= 0 or n > safe,
    }
end

-- Asks the game for the price of the quantity picked (one question at a time).
local function Requote()
    local q = quote
    if not q or q.wait then return end
    if q.want == q.qty then F:ConfirmUpdate(BuySpec(q)); return end
    Call("C_AuctionHouse.CancelCommoditiesPurchase")
    q.qty, q.wait = q.want, true
    Call("C_AuctionHouse.StartCommoditiesPurchase", q.itemID, q.qty)
end

-- The game's quote is the real price. The confirmation only appears when the
-- purchase is still profitable at that price; otherwise it is cancelled.
-- In it the player picks how many (box, slider or Max); each change asks the
-- game again, and Buy stays off until its answer arrives.
local function AskBuy(unit, total)
    local q = quote
    q.unit, q.total = unit, total
    if q.shown then
        q.wait = nil
        if q.want ~= q.qty then Requote() else F:ConfirmUpdate(BuySpec(q)) end
        return
    end
    local r = q.r
    local profit = ProfitAt(q.qty, r.resale, total, q.itemID)
    if profit <= 0 or profit < (settings.ahMinProfit or 0) or profit < (settings.ahMinUnit or 0) * q.qty then
        Call("C_AuctionHouse.CancelCommoditiesPurchase")
        quote = nil
        Say(L.AH_BUY_NOPROFIT:format(ItemName(q.itemID), Money(total), Money(r.cost), Money(r.resale), Signed(profit)))
        F:Render()
        return
    end
    q.shown = true
    local spec = BuySpec(q)
    local tick = 0
    spec.pick = { max = q.max, value = q.qty, onChange = function(n)
        q.want = n
        F:ConfirmUpdate(BuySpec(q))            -- estimate at once
        tick = tick + 1
        local mine = tick
        C_Timer.After(0.4, function() if tick == mine and quote == q then Requote() end end)
    end }
    F:Confirm(spec, nil, function()
        if q.wait or q.want ~= q.qty then
            Call("C_AuctionHouse.CancelCommoditiesPurchase")
            quote = nil
            Say(L.AH_QUOTING)
            return
        end
        Call("C_AuctionHouse.ConfirmCommoditiesPurchase", q.itemID, q.qty)
    end, function()
        Call("C_AuctionHouse.CancelCommoditiesPurchase")
        quote = nil
    end)
end

local function Bought()
    local q = quote
    quote = nil
    if not q then return end
    local r = q.r
    ns.Store:Add({
        type = "ah_buy", with = L.AH_NAME,
        char = Call("UnitName", "player"), realm = Call("GetRealmName"), faction = Call("UnitFactionGroup", "player"),
        zone = Call("GetRealZoneText"),
        gave = {}, gaveMoney = q.total or r.cost,
        got = { { item = q.itemID, name = ItemName(q.itemID), n = q.qty } }, gotMoney = 0,
    })
    local h = settings.ahHold[q.itemID] or { qty = 0, cost = 0, name = ItemName(q.itemID) }
    h.qty, h.cost, h.resale, h.time = h.qty + q.qty, h.cost + (q.total or r.cost), r.resale, time()
    settings.ahHold[q.itemID] = h
    Say(L.AH_BOUGHT:format(q.qty, r.name, Money(q.total or r.cost)), true)
    C_Timer.After(1, function() F:Search(q.itemID) end)
    F:Render()
end

---------------------------------------------------------------------------
-- Post: price prefilled (1c under the cheapest listing, else the planned
-- resale), editable; the player confirms.
---------------------------------------------------------------------------
-- Lowest price that does not lose money on what you paid: cost + deposit,
-- after the cut, +1c.
function F:BreakEven(itemID)
    local h = settings.ahHold[itemID]
    if not (h and h.qty and h.qty > 0) then return 0 end
    local per = h.cost / h.qty
    local dep = DepositFn(itemID)(100) / 100
    return math.ceil((per + dep) / (1 - F:Cut())) + 1
end

-- Price to post at: 1c under the cheapest listing, never below break-even.
-- Second value: true when the market is below your break-even (better wait).
function F:PostPrice(itemID)
    local ladder = ladders[itemID]
    local h = settings.ahHold[itemID]
    local floor = F:BreakEven(itemID)
    local price = (ladder and ladder[1]) and math.max(1, ladder[1].price - 1) or (h and h.resale) or 0
    if price < floor then return floor, true end
    return price, false
end

-- Post = prepare the game's Sell tab: the item goes in, with our price and
-- quantity; the player checks it and clicks the game's own "Create Auction".
-- (Posting straight from the addon is ignored by WoW: Forever - PostCommodity
-- returned nothing and nothing was listed, 2026-11-25; by hand it works.)
function F:Post(itemID, fresh)
    local h = settings.ahHold[itemID]
    local bag = BagCount(itemID)
    if bag <= 0 then Say(L.AH_IN_MAIL); return end
    -- always sell against the current market: refresh old prices first, then go on by itself
    if not fresh and (not ladderAt[itemID] or GetTime() - ladderAt[itemID] > FRESH) then
        F.sellRefresh = itemID
        F:Search(itemID)
        Say(L.AH_SELL_CHECK:format(ItemName(itemID)))
        C_Timer.After(5, function()
            if F.sellRefresh == itemID then F.sellRefresh = nil; F:Post(itemID, true) end
        end)
        return
    end
    local price, under = F:PostPrice(itemID)
    local ladder = ladders[itemID]
    local cheapest = ladder and ladder[1] and ladder[1].price
    local per = (h and h.qty > 0) and h.cost / h.qty or 0
    local depU = DepositFn(itemID)(100) / 100
    if under then
        -- not worth it: the market is under what you paid (+ deposit + cut)
        Say(L.AH_SELL_NOT:format(ItemName(itemID), cheapest and Money(cheapest) or "-", Money(F:BreakEven(itemID))))
        F:Render()
        return
    end
    local loc, stack = BagLocation(itemID)
    if not loc then Say(L.AH_POST_NOITEM); return end
    local qty = math.min(stack or bag, h and math.max(1, h.qty - (h.posted or 0)) or bag)
    local ahf = AuctionHouseFrame
    if not (ahf and ahf.SetPostItem and ahf:IsShown()) then Say(L.AH_PREP_NOAH); return end
    local ok, err = pcall(ahf.SetPostItem, ahf, loc)
    if not ok then Say(L.AH_POST_FAILED:format(tostring(err))); return end
    local status = Call("C_AuctionHouse.GetItemCommodityStatus", loc)
    local isItem = Enum and Enum.ItemCommodityStatus and status == Enum.ItemCommodityStatus.Item
    local sf = isItem and ahf.ItemSellFrame or ahf.CommoditiesSellFrame
    -- the Sell tab fills in the market price when its search answers: set ours after it
    local d = { time = time(), itemID = itemID, price = price, qty = qty, tries = {} }
    settings.ahLastSell = d
    local function Fill()
        local t = { at = GetTime(), shown = sf and sf:IsShown() or false,
            price = sf and sf.PriceInput ~= nil, setAmount = sf and sf.PriceInput and sf.PriceInput.SetAmount ~= nil }
        if t.shown then
            if t.setAmount then t.okPrice = pcall(sf.PriceInput.SetAmount, sf.PriceInput, price) end
            if sf.QuantityInput and sf.QuantityInput.SetQuantity then t.okQty = pcall(sf.QuantityInput.SetQuantity, sf.QuantityInput, qty) end
            if sf.PriceInput and sf.PriceInput.GetAmount then
                local ok, v = pcall(sf.PriceInput.GetAmount, sf.PriceInput)
                t.read = ok and v or nil
            end
        end
        d.tries[#d.tries + 1] = t
    end
    -- the tab fills in its own price when its search answers: set ours again after it
    Fill()
    for _, delay in ipairs({ 0.3, 0.8, 1.5, 3, 5 }) do C_Timer.After(delay, Fill) end
    posting = { itemID = itemID, qty = qty, unit = price, prepared = true }
    local mine = posting
    C_Timer.After(180, function() if posting == mine then posting = nil end end)
    local netU = price * (1 - F:Cut()) - depU
    local profit = math.floor((netU - per) * qty)
    local pct = per > 0 and math.floor((netU - per) * 100 / per + 0.5) or 0
    Say(L.AH_SELL_WORTH:format(ItemName(itemID), cheapest and Money(cheapest) or L.AH_NONE_ELSE, Money(price),
        Money(math.floor(netU * qty)), Money(profit), pct))
    Say(L.AH_PREPARED:format(qty, ItemName(itemID), Money(price)))
end

-- Posts with the game API; every failure is reported in the chat and kept in
-- MilkshaksonTraderDB.settings.ahLastPost for debugging.
function F:DoPost(itemID, qty, unit, confirm, retried)
    local d = { time = time(), itemID = itemID, qty = qty, unit = unit, events = {} }
    settings.ahLastPost = d
    if not unit or unit <= 0 then d.fail = "price"; Say(L.AH_POST_BADPRICE); return end
    local loc, stack = BagLocation(itemID)
    d.loc, d.stack = loc ~= nil, stack
    if not loc then d.fail = "bags"; Say(L.AH_POST_NOITEM); return end
    -- one stack per posting: a quantity bigger than the stack is ignored by the game
    -- (safe default; Blizzard's Sell tab also posts from one item location)
    if stack and qty > stack then qty = stack; d.qty, d.split = qty, true end
    -- Same order as Blizzard's Sell tab: nothing but the item status before the call
    -- (the 3 fireworks posted with a direct call; with extra checks first the elixir got no answer).
    local status = Call("C_AuctionHouse.GetItemCommodityStatus", loc)
    d.status = status
    local isItem = Enum and Enum.ItemCommodityStatus and status == Enum.ItemCommodityStatus.Item
    posting = { itemID = itemID, qty = qty, unit = unit, isItem = isItem }
    local fn = isItem and (confirm and "C_AuctionHouse.ConfirmPostItem" or "C_AuctionHouse.PostItem")
        or (confirm and "C_AuctionHouse.ConfirmPostCommodity" or "C_AuctionHouse.PostCommodity")
    local f = Fn(fn)
    if not f then d.fail = "missing " .. fn; Say(L.AH_POST_FAILED:format(fn)); posting = nil; return end
    local ok, ret
    if isItem then
        ok, ret = pcall(f, loc, settings.ahDuration, qty, nil, unit)
    else
        ok, ret = pcall(f, loc, settings.ahDuration, qty, unit)
    end
    d.call, d.ok, d.ret = fn, ok, ok and tostring(ret) or nil
    -- diagnostics after the call
    d.valid = Call("C_AuctionHouse.IsSellItemValid", loc, false)
    d.copper = Call("C_AuctionHouse.SupportsCopperValues")
    d.ready = Call("C_AuctionHouse.IsThrottledMessageSystemReady")
    d.available = Call("C_AuctionHouse.GetAvailablePostCount", loc)
    d.duration = settings.ahDuration
    if not ok then
        d.fail = tostring(ret)
        posting = nil
        Say(L.AH_POST_FAILED:format(tostring(ret)))
        return
    end
    if ret == true and not confirm then
        -- needsConfirmation (price far from the market): ask, then ConfirmPost*
        d.events[#d.events + 1] = "needsConfirmation"
        posting = nil
        if StaticPopup_Hide then pcall(StaticPopup_Hide, "AUCTION_HOUSE_POST_WARNING") end
        F:Confirm(L.AH_POST_WARN, nil, function() F:DoPost(itemID, qty, unit, true) end)
        return
    end
    local mine = posting
    C_Timer.After(6, function()
        if posting == mine then
            posting = nil
            d.fail = d.fail or "no reply"
            Say(L.AH_POST_NOREPLY:format(qty, Money(unit)))
        end
    end)
end

local function Posted()
    local p = posting
    posting = nil
    if not p then return end
    local h = settings.ahHold[p.itemID]
    if h then h.posted = (h.posted or 0) + p.qty end
    Say(L.AH_POSTED:format(p.qty, ItemName(p.itemID), Money(p.unit)), true)
    if BagCount(p.itemID) > 0 and h and (h.posted or 0) < h.qty then Say(L.AH_POST_MORE) end
    F:Render()
end

---------------------------------------------------------------------------
-- Sale mails: real cut + ah_sale records.
---------------------------------------------------------------------------
local function ReadMail()
    local n = Call("GetInboxNumItems") or 0
    local now = time()
    for i = 1, n do
        local kind, itemName, _, bid, _, deposit, cut, _, _, count = Call("GetInboxInvoiceInfo", i)
        if kind == "seller" and bid and bid > 0 then
            local daysLeft = select(7, Call("GetInboxHeaderInfo", i)) or 30
            local received = now - math.floor((30 - daysLeft) * 86400)
            local key = table.concat({ itemName or "?", bid, cut or 0, count or 1, math.floor(received / 3600) }, "|")
            local keyPrev = table.concat({ itemName or "?", bid, cut or 0, count or 1, math.floor(received / 3600) - 1 }, "|")
            local keyNext = table.concat({ itemName or "?", bid, cut or 0, count or 1, math.floor(received / 3600) + 1 }, "|")
            local seen = settings.ahMailSeen
            if not (seen[key] or seen[keyPrev] or seen[keyNext]) then
                seen[key] = now
                if cut and cut > 0 then settings.ahCutLearned = math.floor(cut * 1000 / bid + 0.5) / 10 end
                ns.Store:Add({
                    type = "ah_sale", with = L.AH_NAME, created = received,
                    char = Call("UnitName", "player"), realm = Call("GetRealmName"), faction = Call("UnitFactionGroup", "player"),
                    gave = { { name = itemName, n = count or 1 } }, gaveMoney = 0,
                    got = {}, gotMoney = bid - (cut or 0),
                    note = L.AH_SALE_NOTE:format(Money(bid), Money(cut or 0), Money(deposit or 0)),
                })
                Say(L.AH_SOLD_MAIL:format(count or 1, itemName or "?", Money(bid), Money(cut or 0), Money(bid - (cut or 0))), true)
                for id, h in pairs(settings.ahHold) do
                    if h.name == itemName then
                        h.sold = (h.sold or 0) + (count or 1)
                        if h.sold >= h.qty then settings.ahHold[id] = nil end
                    end
                end
            end
        end
    end
    for k, t in pairs(settings.ahMailSeen) do
        if now - t > 40 * 86400 then settings.ahMailSeen[k] = nil end
    end
end

---------------------------------------------------------------------------
-- Sale -> mail tracking (diagnostic, 2026-11-30): when does the money mail
-- of a sale arrive? Saved in MilkshaksonTraderDB.settings.ahMailTrack:
--   sold   = "a buyer has been found" chat lines (time, item)
--   notes  = AH notification events (raw args)
--   mails  = every AH mail the first time it is seen (raw invoice values:
--            a "seller_temp_invoice" = sale pending, with an ETA)
--   delays = sale message -> money mail, in seconds
-- Nothing is shown yet: first learn what the game gives on this client.
---------------------------------------------------------------------------
local TRACK_MAX = 40
local function Track()
    local t = settings.ahMailTrack
    if type(t) ~= "table" then t = {}; settings.ahMailTrack = t end
    t.sold, t.notes, t.mails, t.delays = t.sold or {}, t.notes or {}, t.mails or {}, t.delays or {}
    return t
end

local function Push(list, v)
    list[#list + 1] = v
    while #list > TRACK_MAX do table.remove(list, 1) end
end

local function Plain(v)
    if v == nil then return "nil" end
    if issecretvalue and issecretvalue(v) then return "<secret>" end
    return tostring(v)
end

-- ERR_AUCTION_SOLD_S ("A buyer has been found for your auction of %s.") -> pattern
-- (the game's global only parses the game's message)
local soldPattern
local function SoldPattern()
    if soldPattern == nil then
        local s = type(ERR_AUCTION_SOLD_S) == "string" and ERR_AUCTION_SOLD_S or nil
        soldPattern = s and ("^" .. s:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$") or false
    end
    return soldPattern
end

function F:TrackSold(msg)
    local p = SoldPattern()
    if not p or type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return end
    local item = msg:match(p)
    if item then Push(Track().sold, { t = time(), item = item }) end
end

function F:TrackNote(event, ...)
    local args = {}
    for i = 1, select("#", ...) do args[i] = Plain((select(i, ...))) end
    Push(Track().notes, { t = time(), event = event, args = table.concat(args, " | ") })
end

function F:TrackMail()
    local tr = Track()
    tr.seen = tr.seen or {}
    local n = Call("GetInboxNumItems") or 0
    local now = time()
    for i = 1, n do
        local inv = { Call("GetInboxInvoiceInfo", i) }
        local _, _, sender, subject, money, cod, daysLeft = Call("GetInboxHeaderInfo", i)
        if inv[1] then
            local key = table.concat({ Plain(inv[1]), Plain(inv[2]), Plain(inv[4]), Plain(subject) }, "|")
            if not tr.seen[key] then
                tr.seen[key] = now
                local raw = {}
                for k = 1, 12 do raw[k] = Plain(inv[k]) end
                local m = { t = now, kind = Plain(inv[1]), item = Plain(inv[2]), subject = Plain(subject),
                    sender = Plain(sender), money = Plain(money), daysLeft = Plain(daysLeft), raw = table.concat(raw, " | ") }
                -- modern order: type, item, player, bid, buyout, deposit, cut, moneyDelay, etaHour, etaMin, count
                if inv[1] == "seller_temp_invoice" then
                    m.etaHour, m.etaMin, m.moneyDelay = Plain(inv[9]), Plain(inv[10]), Plain(inv[8])
                end
                Push(tr.mails, m)
                -- the money mail of a sale we saw announced: how long it took
                if inv[1] == "seller" and type(inv[2]) == "string" then
                    for _, s in ipairs(tr.sold) do
                        if s.item == inv[2] and not s.mail then
                            s.mail = now
                            local received = now - math.floor((30 - (tonumber(daysLeft) or 30)) * 86400)
                            Push(tr.delays, { item = s.item, sold = s.t, mailSeen = now, mailSent = received,
                                delay = received - s.t })
                            break
                        end
                    end
                end
            end
        end
    end
    for k, t in pairs(tr.seen) do if now - t > 40 * 86400 then tr.seen[k] = nil end end
end

---------------------------------------------------------------------------
-- Confirm dialog (own frame: works the same on every client version).
---------------------------------------------------------------------------
local function ParseMoney(s)
    s = (s or ""):lower()
    local total, any = 0, false
    for digits, u in s:gmatch("(%d+)%s*([gsc]?)") do
        any = true
        local n = tonumber(digits)
        if u == "g" then total = total + n * 10000 elseif u == "s" then total = total + n * 100 else total = total + n end
    end
    return any and total or nil
end
F.ParseMoney = ParseMoney

local function PlainMoney(c)
    local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = g .. "g" end
    if s > 0 then t[#t + 1] = s .. "s" end
    if cp > 0 or #t == 0 then t[#t + 1] = cp .. "c" end
    return table.concat(t, " ")
end

-- Confirmation window. `what` is a text, or a purchase:
-- { title, itemID, qty, rows = { { label, value, color } }, note, okText }.
-- `price` (optional) shows an editable "price each" box; onOK gets it.
local CONF_W = 360
local SPEND_H = 40   -- "You pay" band in purchase confirmations
function F:Confirm(what, price, onOK, onCancel)
    if not confirm then
        confirm = CreateFrame("Frame", "MilkshaksonTraderConfirm", UIParent, "BackdropTemplate")
        confirm:SetSize(CONF_W, 200)
        confirm:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
        confirm:SetFrameStrata("FULLSCREEN_DIALOG")
        confirm:EnableMouse(true)
        if confirm.SetBackdrop then
            confirm:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",   -- solid: nothing shows through
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
                insets = { left = 3, right = 3, top = 3, bottom = 3 } })
            confirm:SetBackdropColor(0.05, 0.05, 0.06, 0.98)
        end
        if ns.Theme then ns.Theme:Skin(confirm, "window", 120) end
        confirm.title = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        confirm.title:SetPoint("TOPLEFT", 16, -14)
        if ns.Theme then ns.Theme:Skin(confirm.title, "title") end
        local sep = confirm:CreateTexture(nil, "ARTWORK")
        sep:SetHeight(1)
        sep:SetPoint("TOPLEFT", 12, -38)
        sep:SetPoint("TOPRIGHT", -12, -38)
        sep:SetColorTexture(1, 1, 1, 0.12)
        -- item: icon, name in its quality color, quantity
        confirm.iconBorder = confirm:CreateTexture(nil, "ARTWORK", nil, 1)
        confirm.iconBorder:SetSize(38, 38)
        confirm.iconBorder:SetPoint("TOPLEFT", 16, -48)
        confirm.icon = confirm:CreateTexture(nil, "ARTWORK", nil, 2)
        confirm.icon:SetSize(36, 36)
        confirm.icon:SetPoint("CENTER", confirm.iconBorder, "CENTER")
        confirm.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        confirm.item = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        confirm.item:SetPoint("TOPLEFT", confirm.iconBorder, "TOPRIGHT", 10, -2)
        confirm.item:SetPoint("RIGHT", -16, 0)
        confirm.item:SetJustifyH("LEFT")
        confirm.qty = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        confirm.qty:SetPoint("BOTTOMLEFT", confirm.iconBorder, "BOTTOMRIGHT", 10, 2)
        -- label / value rows
        confirm.rows = {}
        -- what you pay: a band in big letters, impossible to miss (purchases)
        confirm.spendBg = confirm:CreateTexture(nil, "ARTWORK")
        confirm.spendBg:SetHeight(SPEND_H)
        confirm.spendBg:SetColorTexture(0.55, 0.38, 0, 0.35)
        confirm.spendEdge = confirm:CreateTexture(nil, "ARTWORK", nil, 1)
        confirm.spendEdge:SetWidth(4)
        confirm.spendEdge:SetPoint("TOPLEFT", confirm.spendBg, "TOPLEFT")
        confirm.spendEdge:SetPoint("BOTTOMLEFT", confirm.spendBg, "BOTTOMLEFT")
        confirm.spendEdge:SetColorTexture(1, 0.82, 0, 1)
        confirm.spendLabel = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        confirm.spendLabel:SetPoint("LEFT", confirm.spendBg, "LEFT", 14, 0)
        confirm.spendLabel:SetText(L.AH_SPEND_BIG)
        confirm.spendValue = confirm:CreateFontString(nil, "OVERLAY", _G.GameFontHighlightHuge and "GameFontHighlightHuge" or "GameFontHighlightLarge")
        confirm.spendValue:SetPoint("RIGHT", confirm.spendBg, "RIGHT", -12, 0)
        confirm.spendValue:SetJustifyH("RIGHT")
        for i = 1, 6 do
            local l = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            local v = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            v:SetJustifyH("RIGHT")
            confirm.rows[i] = { l = l, v = v }
        end
        confirm.text = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        confirm.text:SetPoint("TOPLEFT", 16, -50)
        confirm.text:SetPoint("TOPRIGHT", -16, -50)
        confirm.text:SetJustifyH("LEFT")
        confirm.note = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        confirm.note:SetJustifyH("LEFT")
        -- purchase summary in big letters + quantity picker (box, slider, Max)
        confirm.head = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        confirm.head:SetJustifyH("CENTER")
        confirm.pickLabel = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        confirm.pickLabel:SetText(L.AH_QTY_LABEL)
        confirm.pickBox = CreateFrame("EditBox", "MilkshaksonTraderConfirmQty", confirm, "InputBoxTemplate")
        confirm.pickBox:SetSize(60, 20)
        confirm.pickBox:SetAutoFocus(false)
        if confirm.pickBox.SetNumeric then confirm.pickBox:SetNumeric(true) end
        confirm.pickBox:SetPoint("LEFT", confirm.pickLabel, "RIGHT", 10, 0)
        confirm.pickOf = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        confirm.pickOf:SetPoint("LEFT", confirm.pickBox, "RIGHT", 8, 0)
        confirm.pickMax = CreateFrame("Button", "MilkshaksonTraderConfirmMax", confirm, "UIPanelButtonTemplate")
        confirm.pickMax:SetSize(60, 20)
        confirm.pickMax:SetText(L.AH_QTY_MAX)
        local slider = CreateFrame("Slider", "MilkshaksonTraderConfirmSlider", confirm)
        slider:SetOrientation("HORIZONTAL")
        slider:SetHeight(14)
        slider:SetValueStep(1)
        if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
        slider:EnableMouse(true)
        slider:EnableMouseWheel(true)
        local track = slider:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT"); track:SetPoint("RIGHT")
        track:SetHeight(4)
        track:SetColorTexture(1, 1, 1, 0.15)
        local thumb = slider:CreateTexture(nil, "OVERLAY")
        thumb:SetSize(10, 16)
        thumb:SetColorTexture(1, 0.82, 0, 0.9)
        slider:SetThumbTexture(thumb)
        confirm.slider = slider
        confirm.sliderLow = confirm:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        confirm.sliderLow:SetPoint("TOPLEFT", slider, "BOTTOMLEFT", 0, -2)
        confirm.sliderHigh = confirm:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        confirm.sliderHigh:SetPoint("TOPRIGHT", slider, "BOTTOMRIGHT", 0, -2)
        -- one place sets the quantity: box, slider and Max all go through it
        function confirm:SetPick(n, from)
            local p = self.pick
            if not p then return end
            n = math.max(1, math.min(p.max, math.floor(tonumber(n) or p.value)))
            local changed = n ~= p.value
            p.value = n
            self.sync = true
            if from ~= "box" then self.pickBox:SetText(tostring(n)) end
            if from ~= "slider" then self.slider:SetValue(n) end
            self.sync = false
            if changed and p.onChange then p.onChange(n) end
        end
        slider:SetScript("OnValueChanged", function(_, v)
            if confirm.sync then return end
            confirm:SetPick(math.floor((v or 1) + 0.5), "slider")
        end)
        slider:SetScript("OnMouseWheel", function(_, d)
            if confirm.pick then confirm:SetPick(confirm.pick.value + d) end
        end)
        confirm.pickBox:SetScript("OnTextChanged", function(self, user)
            if user and not confirm.sync and tonumber(self:GetText()) then confirm:SetPick(self:GetText(), "box") end
        end)
        confirm.pickBox:SetScript("OnEnterPressed", function(self)
            confirm:SetPick(self:GetText())
            self:ClearFocus()
        end)
        confirm.pickBox:SetScript("OnEditFocusLost", function(self)
            if confirm.pick then self:SetText(tostring(confirm.pick.value)) end
        end)
        confirm.pickMax:SetScript("OnClick", function()
            if confirm.pick then confirm:SetPick(confirm.pick.max) end
        end)
        confirm.price = CreateFrame("EditBox", "MilkshaksonTraderConfirmPrice", confirm, "InputBoxTemplate")
        confirm.price:SetSize(110, 20)
        confirm.price:SetAutoFocus(false)
        confirm.priceLabel = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        confirm.priceLabel:SetText(L.AH_PRICE_LABEL)
        confirm.priceLabel:SetPoint("BOTTOMLEFT", 18, 50)
        confirm.price:SetPoint("LEFT", confirm.priceLabel, "RIGHT", 10, 0)
        confirm.ok = CreateFrame("Button", "MilkshaksonTraderConfirmOK", confirm, "UIPanelButtonTemplate")
        confirm.ok:SetSize(140, 26)
        confirm.ok:SetPoint("BOTTOMRIGHT", confirm, "BOTTOM", -6, 14)
        confirm.cancel = CreateFrame("Button", "MilkshaksonTraderConfirmCancel", confirm, "UIPanelButtonTemplate")
        confirm.cancel:SetSize(140, 26)
        confirm.cancel:SetPoint("BOTTOMLEFT", confirm, "BOTTOM", 6, 14)
        confirm.cancel:SetText(CANCEL or "Cancel")
        confirm.ok:SetScript("OnClick", function()
            local f = confirm.onOK
            local unit = confirm.withPrice and ParseMoney(confirm.price:GetText()) or nil
            confirm.onOK, confirm.onCancel = nil, nil
            confirm:Hide()
            if f then f(unit) end
        end)
        confirm.cancel:SetScript("OnClick", function()
            local f = confirm.onCancel
            confirm.onOK, confirm.onCancel = nil, nil
            confirm:Hide()
            if f then f() end
        end)
        confirm:SetScript("OnHide", function()
            local f = confirm.onCancel
            confirm.onOK, confirm.onCancel = nil, nil
            if f then f() end
        end)
        tinsert(UISpecialFrames, "MilkshaksonTraderConfirm")
        if ns.Theme then ns.Theme:Skin(confirm, "tree") end
    end
    if confirm:IsShown() then confirm:Hide() end
    local spec = type(what) == "table" and what or nil
    local y = -50
    confirm.title:SetText(spec and spec.title or L.AH_CONFIRM_TITLE)
    confirm.ok:SetText(spec and spec.okText or L.AH_CONFIRM)
    local item = spec and spec.itemID
    for _, f in ipairs({ confirm.icon, confirm.iconBorder, confirm.item, confirm.qty }) do f:SetShown(item and true or false) end
    for _, r in ipairs(confirm.rows) do r.l:Hide(); r.v:Hide() end
    confirm.text:SetShown(not spec)
    if spec then
        if item then
            confirm.icon:SetTexture(Call("C_Item.GetItemIconByID", item) or 134400)
            local qc = QualityColor(item)
            confirm.iconBorder:SetColorTexture(qc[1], qc[2], qc[3], 0.9)
            confirm.item:SetText(ItemName(item))
            confirm.item:SetTextColor(qc[1], qc[2], qc[3])
            confirm.qty:SetText(spec.qty and ("x " .. spec.qty) or "")
            y = -98
        end
    else
        confirm.text:SetText(what)
        y = y - math.max(20, math.floor((confirm.text:GetStringHeight() or 20) + 0.5)) - 4
    end
    -- what you pay, in a band
    local spend = spec and spec.spend
    for _, f in ipairs({ confirm.spendBg, confirm.spendEdge, confirm.spendLabel, confirm.spendValue }) do
        f:SetShown(spend and true or false)
    end
    if spend then
        confirm.spendBg:ClearAllPoints()
        confirm.spendBg:SetPoint("TOPLEFT", 12, y)
        confirm.spendBg:SetPoint("TOPRIGHT", -12, y)
        y = y - SPEND_H - 10
    end
    -- big summary + quantity picker (purchases)
    local pick = spec and spec.pick
    confirm.pick = pick
    for _, f in ipairs({ confirm.head, confirm.pickLabel, confirm.pickBox, confirm.pickOf, confirm.pickMax,
        confirm.slider, confirm.sliderLow, confirm.sliderHigh }) do f:SetShown(pick and true or false) end
    if pick then
        confirm.head:ClearAllPoints()
        confirm.head:SetPoint("TOPLEFT", 16, y)
        confirm.head:SetPoint("TOPRIGHT", -16, y)
        y = y - 30
        confirm.pickLabel:ClearAllPoints()
        confirm.pickLabel:SetPoint("TOPLEFT", 18, y - 3)
        confirm.pickOf:SetText(L.AH_QTY_OF:format(pick.max))
        confirm.pickMax:ClearAllPoints()
        confirm.pickMax:SetPoint("TOPRIGHT", -18, y)
        y = y - 28
        confirm.slider:ClearAllPoints()
        confirm.slider:SetPoint("TOPLEFT", 22, y)
        confirm.slider:SetPoint("TOPRIGHT", -22, y)
        confirm.sync = true
        confirm.slider:SetMinMaxValues(1, math.max(1, pick.max))
        confirm.slider:SetValue(pick.value)
        confirm.pickBox:SetText(tostring(pick.value))
        confirm.sync = false
        confirm.slider:SetShown(pick.max > 1)
        confirm.sliderLow:SetShown(pick.max > 1)
        confirm.sliderHigh:SetShown(pick.max > 1)
        confirm.sliderLow:SetText("1")
        confirm.sliderHigh:SetText(tostring(pick.max))
        y = y - (pick.max > 1 and 34 or 4)
    end
    if spec then
        for i, r in ipairs(confirm.rows) do
            if spec.rows and spec.rows[i] then
                r.l:ClearAllPoints(); r.v:ClearAllPoints()
                r.l:SetPoint("TOPLEFT", 18, y)
                r.v:SetPoint("TOPRIGHT", -18, y)
                r.l:Show(); r.v:Show()
                y = y - 20
            end
        end
    end
    confirm.note:ClearAllPoints()
    confirm.note:SetPoint("TOPLEFT", 18, y - 4)
    confirm.note:SetPoint("RIGHT", -18, 0)
    if spec and (spec.note or pick) then y = y - 22 end
    F:ConfirmUpdate(spec)
    confirm.withPrice = price ~= nil
    confirm.price:SetShown(price ~= nil)
    confirm.priceLabel:SetShown(price ~= nil)
    if price then confirm.price:SetText(PlainMoney(price)); y = y - 30 end
    confirm:SetHeight(-y + 58)
    confirm.onOK, confirm.onCancel = onOK, onCancel
    confirm:Show()
end

-- New texts for the open confirmation (same rows): summary, rows, note, OK on/off.
function F:ConfirmUpdate(spec)
    if not confirm then return end
    for i, r in ipairs(confirm.rows) do
        local row = spec and spec.rows and spec.rows[i]
        if row then
            r.l:SetText(row[1])
            r.v:SetText(row[2])
            local c = row[3] or { 1, 1, 1 }
            r.v:SetTextColor(c[1], c[2], c[3])
        end
    end
    confirm.head:SetText(spec and spec.head or "")
    if spec and spec.spend then
        confirm.spendValue:SetText(spec.spend)
        -- red when your gold does not cover it
        if spec.spendLow then confirm.spendValue:SetTextColor(1, 0.3, 0.3) else confirm.spendValue:SetTextColor(1, 1, 1) end
    end
    if spec and spec.qty and spec.itemID then confirm.qty:SetText("x " .. spec.qty) end
    confirm.note:SetText(spec and spec.note or "")
    if confirm.ok.SetEnabled then confirm.ok:SetEnabled(not (spec and spec.okOff)) end
end

---------------------------------------------------------------------------
-- Search list: add (ID, name, link text or drag an item), remove, search.
---------------------------------------------------------------------------
local W_ROWS, W_ROW_H = 10, 22
local watchOffset, watchIds, rowEntry = 0, {}, {}
local suggest = {}               -- autocomplete entries shown under the box

function F:Watch() return settings.ahWatch end

function F:IsWatched(id)
    for _, x in ipairs(settings.ahWatch) do if x == id then return true end end
    return false
end

function F:WatchAdd(id)
    for _, x in ipairs(settings.ahWatch) do if x == id then return false end end
    settings.ahWatch[#settings.ahWatch + 1] = id
    settings.ahIgnore[id] = nil
    Say(L.AH_WATCH_ADD:format(ItemName(id)))
    F:RenderWatch()
    return true
end

function F:WatchRemove(id)
    local w = settings.ahWatch
    for i = #w, 1, -1 do
        if w[i] == id then
            table.remove(w, i)
            Say(L.AH_WATCH_DEL:format(ItemName(id)))
            F:RenderWatch()
            return true
        end
    end
    return false
end

function F:WatchToggle(id)
    if not F:WatchRemove(id) then F:WatchAdd(id) end
end

-- Ignore list: items that can't be resold (or that you just don't want) are
-- never suggested again until you take them out (tab "Ignored").
function F:IsIgnored(id) return settings.ahIgnore[id] ~= nil end

function F:Ignored()
    local t = {}
    for id, v in pairs(settings.ahIgnore) do t[#t + 1] = { id = id, v = v } end
    table.sort(t, function(a, b) return (a.v.t or 0) > (b.v.t or 0) end)
    return t
end

function F:Ignore(id)
    if not id or settings.ahIgnore[id] then return false end
    settings.ahIgnore[id] = { name = NonEmpty(ItemName(id)), t = time() }
    for i = #results, 1, -1 do
        if results[i].itemID == id then table.remove(results, i) end
    end
    local w = settings.ahWatch
    for i = #w, 1, -1 do if w[i] == id then table.remove(w, i) end end
    Say(L.AH_IGNORED:format(ItemName(id)))
    F:RenderWatch()
    F:Render()
    return true
end

function F:Unignore(id)
    if not settings.ahIgnore[id] then return false end
    settings.ahIgnore[id] = nil
    Say(L.AH_UNIGNORED:format(ItemName(id)))
    UpdateItem(id)
    F:Render()
    return true
end

local function ItemFromText(t)
    t = t or ""
    return tonumber(t:match("item:(%d+)") or t:match("^%s*(%d+)%s*$"))
end
F.ItemFromText = ItemFromText

---------------------------------------------------------------------------
-- Name search: items the addon already knows (scans, searches, bags, history)
-- answer at once; with the Auction House open, a browse search by name adds
-- what is listed there. Shown as an autocomplete list under the box.
---------------------------------------------------------------------------
local function LearnBags()
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, last do
        local n = Call("C_Container.GetContainerNumSlots", bag) or 0
        for slot = 1, n do
            local info = Call("C_Container.GetContainerItemInfo", bag, slot)
            if type(info) == "table" and info.itemID and not names[info.itemID] then
                local nm = info.itemName or (info.hyperlink and info.hyperlink:match("%[(.-)%]"))
                    or Call("C_Item.GetItemNameByID", info.itemID)
                if nm then names[info.itemID] = nm end
            end
        end
    end
end

function F:Candidates(text, max)
    max = max or 8
    local q = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if #q < 2 then return {} end
    LearnBags()
    for _, id in ipairs(settings.ahWatch) do names[id] = names[id] or Call("C_Item.GetItemNameByID", id) end
    local pre, mid, seen = {}, {}, {}
    local function Try(id, nm)
        if not (id and nm) or seen[id] then return end
        local l = nm:lower()
        local at = l:find(q, 1, true)
        if at then
            seen[id] = true
            local t = (at == 1) and pre or mid
            t[#t + 1] = { id = id, name = nm }
        end
    end
    for id in pairs(browse.ids) do Try(id, names[id]) end
    for id, nm in pairs(names) do Try(id, nm) end
    local byName = function(x, y) return x.name < y.name end
    table.sort(pre, byName); table.sort(mid, byName)
    local out = {}
    for _, t in ipairs({ pre, mid }) do
        for _, c in ipairs(t) do
            if #out < max then out[#out + 1] = c end
        end
    end
    return out
end

local function RenderSuggest()
    local f = watchFrame
    if not f then return end
    local text = f.input:GetText() or ""
    local list = (ItemFromText(text) or text == "") and {} or F:Candidates(text, #f.sug)
    wipe(suggest)
    for i, c in ipairs(list) do suggest[i] = c end
    for i, b in ipairs(f.sug) do
        local c = suggest[i]
        if c then
            b.icon:SetTexture(Call("C_Item.GetItemIconByID", c.id) or 134400)
            b.text:SetText(c.name)
            b:Show()
        else
            b:Hide()
        end
    end
    local searching = browse.pending and browse.text == text
    f.sugInfo:SetText(searching and L.AH_WATCH_SEARCHING or (#suggest == 0 and text ~= "" and not ItemFromText(text)
        and (AuctionHouseFrame and AuctionHouseFrame:IsShown() and L.AH_WATCH_NONE or L.AH_WATCH_NONE_AH) or ""))
    f.sugBox:SetShown(#suggest > 0)
end
F.RenderSuggest = RenderSuggest

-- Browse the Auction House by name (only while it is open).
function F:BrowseName(text)
    if not (Fn("C_AuctionHouse.SendBrowseQuery") and AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return false end
    if not text or #text < 3 then return false end
    browse.text, browse.pending = text, true
    local sorts = {}
    if Enum and Enum.AuctionHouseSortOrder then sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false } } end
    Call("C_AuctionHouse.SendBrowseQuery", { searchString = text, sorts = sorts, filters = {}, itemClassFilters = {} })
    return true
end

local function ReadBrowse()
    local res = Call("C_AuctionHouse.GetBrowseResults")
    if type(res) ~= "table" then return end
    browse.pending = false
    for _, r in ipairs(res) do
        local key = r.itemKey
        local id = key and key.itemID
        if id then
            browse.ids[id] = true
            if not names[id] then
                local info = Call("C_AuctionHouse.GetItemKeyInfo", key)
                names[id] = (type(info) == "table" and info.itemName) or Call("C_Item.GetItemNameByID", id) or names[id]
            end
        end
    end
    RenderSuggest()
end

local browseTimer
local function OnTyping()
    RenderSuggest()
    local text = watchFrame.input:GetText() or ""
    if ItemFromText(text) or #text < 3 then return end
    local my = {}
    browseTimer = my
    C_Timer.After(0.6, function()
        if browseTimer == my and (watchFrame.input:GetText() or "") == text then
            F:BrowseName(text)
            RenderSuggest()
        end
    end)
end

local function AddFromBox()
    local box = watchFrame.input
    local text = box:GetText() or ""
    local id = ItemFromText(text)
    if not id and suggest[1] then id = suggest[1].id end
    if not id and text ~= "" and Fn("C_Item.GetItemInfoInstant") then
        id = Call("C_Item.GetItemInfoInstant", text)   -- exact name of a cached item
    end
    if id then
        F:WatchAdd(id)
        box:SetText("")
        RenderSuggest()
    elseif F:BrowseName(text) then
        RenderSuggest()
    else
        Say(L.AH_WATCH_BAD)
    end
end

function F:LinkToList(link)
    local id = type(link) == "string" and ItemFromText(link)
    if not id then return false end
    local listOpen = watchFrame and watchFrame:IsShown()
    local keepOpen = panel and panel:IsShown() and panelTab == "keep"
    if not (listOpen or keepOpen) then return false end
    if IsModifiedClick and not IsModifiedClick("CHATLINK") then return false end
    local chat = (ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow())
        or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow and ChatFrameUtil.GetActiveWindow())
    if chat and not (listOpen and chat == watchFrame.input) then return false end
    -- "To use" tab open (and no search list window): asks to keep it
    if not listOpen then
        if not F:IsKept(id) then F:Ask("keep", id) end
        return true
    end
    watchFrame.input:SetText(link)
    watchFrame.input:SetFocus()
    RenderSuggest()
    return true
end

local function AddFromCursor()
    local kind, id = Call("GetCursorInfo")
    if kind == "item" and id then
        F:WatchAdd(id)
        Call("ClearCursor")
        return true
    end
end

-- Scroll bar for the paged lists (rows + offset): drag the thumb, click the
-- track or use the wheel on it. Hidden when everything fits.
local function PageBar(parent, onScroll)
    local bar = CreateFrame("Slider", nil, parent)
    bar:SetWidth(8)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.06)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0.75, 0.75, 0.75, 0.6)
    thumb:SetSize(8, 30)
    bar:SetThumbTexture(thumb)
    bar.thumb = thumb
    bar.offset = 0
    bar:SetScript("OnValueChanged", function(self, v)
        if self.sync then return end
        onScroll(math.floor((v or 0) + 0.5))
    end)
    bar:EnableMouseWheel(true)
    bar:SetScript("OnMouseWheel", function(self, d) onScroll(self.offset - d) end)
    bar:SetScript("OnEnter", function() thumb:SetColorTexture(1, 0.82, 0, 0.8) end)
    bar:SetScript("OnLeave", function() thumb:SetColorTexture(0.75, 0.75, 0.75, 0.6) end)
    function bar:Update(total, visible, offset)
        local max = math.max(0, total - visible)
        self.offset = offset
        if max <= 0 then self:Hide(); return end
        self:Show()
        self.sync = true
        self:SetMinMaxValues(0, max)
        self:SetValue(offset)
        self.sync = false
        thumb:SetHeight(math.max(16, math.floor((self:GetHeight() or 100) * visible / total)))
    end
    bar:Hide()
    return bar
end

function F:RenderWatch()
    if not watchFrame or not watchFrame:IsShown() then return end
    local w = settings.ahWatch
    watchOffset = math.max(0, math.min(watchOffset, #w - W_ROWS))
    watchFrame.empty:SetShown(#w == 0)
    watchFrame.bar:Update(#w, W_ROWS, watchOffset)
    for i = 1, W_ROWS do
        local row, id = watchFrame.rows[i], w[i + watchOffset]
        watchIds[i] = id
        if id then
            row.icon:SetTexture(Call("C_Item.GetItemIconByID", id) or 134400)
            row.name:SetText(ItemName(id))
            row:Show()
        else
            row:Hide()
        end
    end
end

local function BuildWatch()
    watchFrame = CreateFrame("Frame", "MilkshaksonTraderWatch", UIParent, "BackdropTemplate")
    local f = watchFrame
    f:SetSize(260, 132 + W_ROWS * W_ROW_H)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        f:SetBackdropColor(0, 0, 0, 0.92)
    end
    if ns.Theme then ns.Theme:Skin(f, "window", 180) end
    f:EnableMouse(true)
    f:SetMovable(true)
    if MilkshaksonUI and MilkshaksonUI.Fit then MilkshaksonUI:Fit(f) end
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetScript("OnReceiveDrag", AddFromCursor)
    f:SetScript("OnMouseUp", AddFromCursor)
    tinsert(UISpecialFrames, "MilkshaksonTraderWatch")
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText(L.AH_WATCH_TITLE)
    if ns.Theme then ns.Theme:Skin(title, "title") end
    ns:TitleBar(f)
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", 12, -30)
    hint:SetPoint("RIGHT", -12, 0)
    hint:SetJustifyH("LEFT")
    hint:SetText(L.AH_WATCH_HINT)
    f.input = CreateFrame("EditBox", "MilkshaksonTraderWatchInput", f, "InputBoxTemplate")
    f.input:SetSize(160, 20)
    f.input:SetPoint("TOPLEFT", 18, -64)
    f.input:SetAutoFocus(false)
    f.input:SetScript("OnEnterPressed", AddFromBox)
    f.input:SetScript("OnTextChanged", function(_, user) if user then OnTyping() end end)
    f.input:SetScript("OnEscapePressed", function(self) self:SetText(""); RenderSuggest(); self:ClearFocus() end)
    f.input:SetScript("OnReceiveDrag", AddFromCursor)
    f.input:SetScript("OnMouseDown", function() AddFromCursor() end)
    local add = CreateFrame("Button", "MilkshaksonTraderWatchAdd", f, "UIPanelButtonTemplate")
    add:SetSize(64, 22)
    add:SetPoint("LEFT", f.input, "RIGHT", 6, 0)
    add:SetText(L.AH_WATCH_ADD_BTN)
    add:SetScript("OnClick", AddFromBox)
    f.sugInfo = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.sugInfo:SetPoint("TOPLEFT", f.input, "BOTTOMLEFT", -4, -2)
    f.sugBox = CreateFrame("Frame", "MilkshaksonTraderWatchSuggest", f, "BackdropTemplate")
    f.sugBox:SetPoint("TOPLEFT", f.input, "BOTTOMLEFT", -6, -2)
    f.sugBox:SetSize(236, 8 * 20 + 8)
    f.sugBox:SetFrameLevel(f:GetFrameLevel() + 20)
    if f.sugBox.SetBackdrop then
        f.sugBox:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10,
            insets = { left = 2, right = 2, top = 2, bottom = 2 } })
        f.sugBox:SetBackdropColor(0.05, 0.05, 0.05, 1)
        if ns.Theme then ns.Theme:Skin(f.sugBox, "box") end
    end
    f.sugBox:Hide()
    f.sug = {}
    for i = 1, 8 do
        local b = CreateFrame("Button", nil, f.sugBox)
        b:SetSize(228, 20)
        b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 20)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(16, 16)
        b.icon:SetPoint("LEFT", 2, 0)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
        b.text:SetPoint("RIGHT", -2, 0)
        b.text:SetJustifyH("LEFT")
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.12)
        b:SetScript("OnClick", function()
            local c = suggest[i]
            if c then F:WatchAdd(c.id); f.input:SetText(""); RenderSuggest() end
        end)
        f.sug[i] = b
    end
    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.empty:SetPoint("TOPLEFT", 14, -108)
    f.empty:SetText(L.AH_WATCH_EMPTY)
    f.rows = {}
    for i = 1, W_ROWS do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(236, W_ROW_H)
        row:SetPoint("TOPLEFT", 12, -104 - (i - 1) * W_ROW_H)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 0, 0)
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetPoint("RIGHT", -28, 0)
        row.name:SetJustifyH("LEFT")
        row.del = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.del:SetSize(24, 18)
        row.del:SetPoint("RIGHT", 0, 0)
        row.del:SetText("x")
        row.del:SetScript("OnClick", function() if watchIds[i] then F:WatchRemove(watchIds[i]) end end)
        f.rows[i] = row
    end
    f.bar = PageBar(f, function(v) watchOffset = v; F:RenderWatch() end)
    f.bar:SetPoint("TOPLEFT", 250, -104)
    f.bar:SetHeight(W_ROWS * W_ROW_H)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, d) watchOffset = watchOffset - d; F:RenderWatch() end)
    f:SetScript("OnShow", function() F:RenderWatch() end)
    if ns.Theme then ns.Theme:Skin(f, "tree") end
    f:Hide()
end

function F:ToggleWatchFrame(show)
    if not watchFrame then BuildWatch() end
    if show == nil then show = not watchFrame:IsShown() end
    if show then
        watchFrame:ClearAllPoints()
        if panel and panel:IsShown() then
            watchFrame:SetPoint("TOPLEFT", panel, "TOPRIGHT", 4, 0)
        else
            watchFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
        end
    end
    -- Above the Settings window when opened from Options (it is HIGH strata).
    watchFrame:SetFrameStrata(SettingsPanel and SettingsPanel:IsShown() and "DIALOG" or "HIGH")
    if show then watchFrame:Raise() end
    watchFrame:SetShown(show)
    F:RenderWatch()
end

---------------------------------------------------------------------------
-- Panel beside the Auction House.
---------------------------------------------------------------------------
-- Bought to resell: in the bags (ready to post) first, then in the mailbox,
-- then already posted; newest first in each group.
local function HoldStage(id, h)
    if BagCount(id) > 0 then return 1 end
    local left = h.qty - (h.posted or 0) - (h.sold or 0)
    if (h.posted or 0) > 0 and left <= 0 then return 3 end
    return 2
end
function F:ToPost()
    local n = 0
    for id, h in pairs(settings.ahHold) do if HoldStage(id, h) == 1 then n = n + 1 end end
    return n
end

local function Entries()
    wipe(entries)
    if panelTab == "post" then
        for id, h in pairs(settings.ahHold) do
            entries[#entries + 1] = { kind = "hold", itemID = id, h = h, stage = HoldStage(id, h) }
        end
        table.sort(entries, function(a, b)
            if a.stage ~= b.stage then return a.stage < b.stage end
            return (a.h.time or 0) > (b.h.time or 0)
        end)
        return entries
    end
    if panelTab == "market" then
        wipe(entries)
        local rank = ns.Market and ns.Market:Rank() or {}
        local list = {}
        for _, m in ipairs(rank) do
            if not settings.ahIgnore[m.id] then list[#list + 1] = m end
        end
        -- bargains first (deepest under the mean), then the steadiest
        table.sort(list, function(a, b)
            if a.bargain ~= b.bargain then return a.bargain end
            if a.bargain then return a.drop > b.drop end
            return a.score > b.score
        end)
        for _, m in ipairs(list) do
            entries[#entries + 1] = { kind = "market", itemID = m.id, m = m, r = Evaluate(m.id), n = #entries }
        end
        -- after a search: the ones you can flip now first (biggest profit on top),
        -- then the rest in the order above
        table.sort(entries, function(a, b)
            if (a.r ~= nil) ~= (b.r ~= nil) then return a.r ~= nil end
            if a.r then return a.r.profit > b.r.profit end
            return a.n < b.n
        end)
        return entries
    end
    if panelTab == "vendor" then
        wipe(entries)
        return ns.Vendor and ns.Vendor:Entries(entries) or entries
    end
    if panelTab == "keep" then
        wipe(entries)
        for id, v in pairs(settings.ahKeep) do entries[#entries + 1] = { kind = "keep", itemID = id, v = v } end
        table.sort(entries, function(a, b) return (a.v.t or 0) > (b.v.t or 0) end)
        return entries
    end
    if panelTab == "ignored" then
        wipe(entries)
        for _, x in ipairs(F:Ignored()) do entries[#entries + 1] = { kind = "ignored", itemID = x.id, v = x.v } end
        return entries
    end
    if panelTab == "list" then
        -- only what is in the search list (bought ones first, to post)
        wipe(entries)
        for _, id in ipairs(settings.ahWatch) do
            local h = settings.ahHold[id]
            if h then entries[#entries + 1] = { kind = "hold", itemID = id, h = h } end
        end
        -- then the ones you can flip now (biggest profit first), then the rest
        local buy, watch = {}, {}
        for _, id in ipairs(settings.ahWatch) do
            if not settings.ahHold[id] then
                local r = Evaluate(id)
                if r then buy[#buy + 1] = { kind = "buy", itemID = id, r = r }
                else watch[#watch + 1] = { kind = "watch", itemID = id } end
            end
        end
        table.sort(buy, function(a, b) return a.r.profit > b.r.profit end)
        for _, e in ipairs(buy) do entries[#entries + 1] = e end
        for _, e in ipairs(watch) do entries[#entries + 1] = e end
        return entries
    end
    for _, r in ipairs(results) do
        if not settings.ahHold[r.itemID] then entries[#entries + 1] = { kind = "buy", itemID = r.itemID, r = r } end
    end
    return entries
end
F.Entries = Entries

local function Status()
    if ns.Vendor and (ns.Vendor:Busy() or panelTab == "vendor") then return ns.Vendor:Status() end
    if quick then
        if quick.phase == "browse" then
            local n = 0
            for _ in pairs(quick.seen) do n = n + 1 end
            return L.AH_QUICK_BROWSE:format(n)
        end
        return L.AH_QUICK_SEARCH:format((quick.n or 0) - #searchQueue, quick.n or 0)
    end
    if scanning then
        if scanning.phase == "wait" then return L.AH_SCAN_WAITING end
        return L.AH_SCANNING:format(scanning.i or 0, scanning.n or 0)
    end
    if searching then return L.AH_SEARCHING:format(ItemName(searching)) end
    local cut = settings.ahCutLearned and L.AH_CUT_REAL:format(settings.ahCutLearned) or L.AH_CUT_OPT:format(settings.ahCut)
    return L.AH_STATUS:format(#results, cut)
end

function F:SetTab(t)
    panelTab = t
    offset = 0
    F:Render()
end
function F:Tab() return panelTab end

-- Walking goblin shown while searching: Gazlowe's creature display (7052), else
-- the NPC by ID (Gazlowe 3391, Booty Bay Bruiser 4624). Models load
-- asynchronously: each try gets a moment before the next; what happened is kept
-- in settings.ahGoblin (SavedVariables) for diagnostics.
local GOBLIN_TRIES = { { "display", 7052 }, { "creature", 3391 }, { "creature", 4624 } }
local WALK, CHEER = 4, 68   -- AnimationData: Walk, EmoteCheer
local SPEED, GW, GH, GY = 45, 70, 86, 34   -- model size and height above the box bottom
local BUSY_ROWS = 5                          -- rows of finds shown above the goblin's strip
function F:Goblin(box)
    -- a strip at the bottom of the list box (the finds are listed above it)
    local g = CreateFrame("Frame", nil, box)
    g:SetPoint("BOTTOMLEFT", 4, 4)
    g:SetPoint("BOTTOMRIGHT", -4, 4)
    g:SetHeight(3 * ROW_H - 8)
    g:Hide()
    local line = g:CreateTexture(nil, "BORDER")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 4, 0)
    line:SetPoint("TOPRIGHT", -4, 0)
    line:SetColorTexture(1, 1, 1, 0.08)
    g.text = g:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    g.text:SetPoint("BOTTOMLEFT", 8, 4)
    g.text:SetPoint("BOTTOMRIGHT", -8, 4)
    g.text:SetJustifyH("CENTER")
    local hint = g:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("BOTTOM", g.text, "TOP", 0, 3)
    hint:SetText(L.AH_BUSY)
    local m = CreateFrame("PlayerModel", "MilkshaksonTraderGoblin", g)
    m:SetSize(GW, GH)
    m:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 4, GY)
    g.model, g.x, g.dir, g.try, g.loaded = m, 0, 1, 0, false
    local function Note(what)
        if not settings then return end
        local fid = m.GetModelFileID and select(2, pcall(m.GetModelFileID, m))
        settings.ahGoblin = { try = g.try, what = what, fileID = tostring(fid), t = time() }
    end
    local function Anim(a) if m.SetAnimation then pcall(m.SetAnimation, m, a) end end
    local function Face()
        if m.SetFacing then pcall(m.SetFacing, m, g.dir > 0 and math.pi / 2 or -math.pi / 2) end
    end
    local function Walk()
        g.phase = "walk"
        Anim(WALK)
        Face()
    end
    -- found something to flip: he cheers
    function g:Cheer()
        if not self:IsShown() or self.phase == "cheer" then return end
        self.phase, self.left = "cheer", 2
        Anim(CHEER)
    end
    local Next
    Next = function()
        g.try = g.try + 1
        local t = GOBLIN_TRIES[g.try]
        if not t then Note("none loaded"); return end
        if m.ClearModel then pcall(m.ClearModel, m) end
        local ok = pcall(t[1] == "display" and m.SetDisplayInfo or m.SetCreature, m, t[2])
        Note(t[1] .. " " .. t[2] .. (ok and " set" or " error"))
        -- not loaded in 2 s: next one
        if C_Timer and C_Timer.After then
            local mine = g.try
            C_Timer.After(2, function()
                if g.try == mine and not g.loaded then Next() end
            end)
        end
    end
    m:SetScript("OnModelLoaded", function()
        g.loaded = true
        Note("loaded")
        Walk()
    end)
    g:SetScript("OnShow", function()
        if g.try == 0 then Next() end
        Walk()
    end)
    g:SetScript("OnUpdate", function(self, el)
        el = el or 0
        self.left = (self.left or 0) - el
        if self.phase == "walk" then
            local w = math.max(0, (box:GetWidth() or 300) - GW - 8)
            self.x = self.x + self.dir * SPEED * el
            if self.x >= w and self.dir > 0 then self.x, self.dir = w, -1; Face()
            elseif self.x <= 0 and self.dir < 0 then self.x, self.dir = 0, 1; Face() end
        elseif self.left <= 0 then   -- cheer over
            Walk()
        end
        m:ClearAllPoints()
        m:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 4 + self.x, GY)
    end)
    return g
end

local XAction, LayoutRow
QualityColor = function(itemID)
    local q = Call("C_Item.GetItemQualityByID", itemID)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c and c.r then return { c.r, c.g, c.b } end
    return { 1, 0.82, 0 }
end

-- What the "x" of a row does (nil = no x).
XAction = function(e)
    if e.kind == "ignored" then return nil end
    if e.kind == "hold" then return "hold" end
    if e.kind == "vhold" then return "vhold" end
    if panelTab == "list" then return "unwatch" end
    if e.kind == "buy" or e.kind == "market" or e.kind == "vendor" then return "ignore" end
    return nil
end

-- Right column from right to left: action button, + List / In list, x; the
-- texts end before the leftmost one, so nothing is drawn over them.
LayoutRow = function(row)
    local x = -6
    local tall = row.acts and row.acts:IsShown()   -- (tall row: the right column sits on the name's line)
    local function Place(f, w)
        f:ClearAllPoints()
        if tall then f:SetPoint("TOPRIGHT", row, "TOPRIGHT", x, -6) else f:SetPoint("RIGHT", row, "RIGHT", x, 0) end
        x = x - w - 4
    end
    if row.btn:IsShown() and not tall then Place(row.btn, 70) end   -- (tall: it's on the action line)
    if row.add:IsShown() or row.inList:IsShown() then Place(row.add, 56) end
    if row.ign:IsShown() then Place(row.ign, 20) end
    row.name:SetPoint("RIGHT", row, "RIGHT", x, 0)
    row.line:SetPoint("RIGHT", row, "RIGHT", x, 0)
end

function F:XClick(owner, e)
    local a = e and XAction(e)
    if a == "ignore" or a == "vhold" or a == "unwatch" then
        F:Ask(a, e.itemID)
    elseif a == "hold" then
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(owner, function(_, root)
                root:CreateTitle(ItemName(e.itemID))
                root:CreateButton(L.AH_HOLD_DROP, function() F:Ask("hold", e.itemID) end)
                root:CreateButton(L.AH_IGNORE_ITEM, function() F:Ask("holdIgnore", e.itemID) end)
            end)
        else
            F:Ask("hold", e.itemID)
        end
    end
end

-- Adding to / removing from a list always asks first (the item, what happens, OK / Cancel).
local ASK = {
    add        = { "AH_ASK_ADD_TITLE", "AH_ACT_ADD", "AH_ASK_ADD_NOTE", function(id) F:WatchAdd(id) end },
    unwatch    = { "AH_ASK_UNWATCH_TITLE", "AH_ACT_UNWATCH", "AH_ASK_UNWATCH_NOTE", function(id) F:WatchRemove(id) end },
    ignore     = { "AH_ASK_IGNORE_TITLE", "AH_ACT_IGNORE", "AH_ASK_IGNORE_NOTE", function(id) F:Ignore(id) end },
    unignore   = { "AH_ASK_UNIGNORE_TITLE", "AH_UNIGNORE", "AH_ASK_UNIGNORE_NOTE", function(id) F:Unignore(id) end },
    hold       = { "AH_ASK_HOLD_TITLE", "AH_HOLD_DROP", "AH_ASK_HOLD_NOTE", function(id) F:HoldRemove(id) end },
    holdIgnore = { "AH_ASK_IGNORE_TITLE", "AH_ACT_IGNORE", "AH_ASK_IGNORE_NOTE",
        function(id) F:HoldRemove(id, true); F:Ignore(id) end },
    vhold      = { "AH_ASK_HOLD_TITLE", "AH_ACT_REMOVE", "VD_HOLD_TIP", function(id) ns.Vendor:HoldRemove(id) end },
    keep       = { "AH_ASK_KEEP_TITLE", "AH_ACT_USE", "AH_ASK_KEEP_NOTE", function(id) F:KeepAdd(id) end },
    resell     = { "AH_ASK_RESELL_TITLE", "AH_ACT_RESELL", "AH_ASK_RESELL_NOTE", function(id) F:KeepRemove(id, true) end },
    unkeep     = { "AH_ASK_UNKEEP_TITLE", "AH_ACT_REMOVE", "AH_ASK_UNKEEP_NOTE", function(id) F:KeepRemove(id) end },
}
function F:Ask(key, id)
    local d = ASK[key]
    if not (d and id) then return end
    F:Confirm({ title = L[d[1]], itemID = id, okText = L[d[2]], note = L[d[3]] }, nil, function()
        d[4](id)
        F:Render()
    end)
end

-- "Search AH" on a bought item: fresh prices for that item alone (its Sell
-- price follows them), and the game's own Auction House search opened on it.
function F:SearchAH(itemID)
    F:Search(itemID)
    Say(L.AH_SEARCH_ONE:format(ItemName(itemID)), true)
    F:Render()
    -- gear (not a commodity) gets no commodity answer: free the Search buttons again
    C_Timer.After(4, function()
        if searching == itemID then searching = nil; F:Render() end
    end)
    -- the game's search a moment later (not on top of ours: the AH throttles queries)
    C_Timer.After(1, function() F:OpenAHSearch(itemID) end)
end

-- The game's Buy tab with the item's name in its search box, searched.
-- What worked is kept in settings.ahLastOpen (diagnostics).
function F:OpenAHSearch(itemID)
    local ahf = AuctionHouseFrame
    local d = { t = time(), itemID = itemID, steps = {} }
    settings.ahLastOpen = d
    if not (ahf and ahf:IsShown()) then d.steps[1] = "no AH"; Say(L.AH_PREP_NOAH); return false end
    local name = ItemName(itemID)
    if name:find("^item:") then d.steps[1] = "no name"; return false end
    if ahf.SetDisplayMode and AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.Buy then
        d.steps[#d.steps + 1] = "buy tab " .. tostring(pcall(ahf.SetDisplayMode, ahf, AuctionHouseFrameDisplayMode.Buy))
    end
    local bar = ahf.SearchBar
    local box = bar and bar.SearchBox
    if not (box and box.SetText) then d.steps[#d.steps + 1] = "no search box"; return false end
    box:SetText(name)
    if bar.StartSearch then
        d.steps[#d.steps + 1] = "search " .. tostring(pcall(bar.StartSearch, bar))
    end
    return true
end

-- Done with a bought item: sold it (by hand, to a player, a sale mail not
-- matched) or keeping it. Either way it leaves the list, after your OK.
local function AskDone(id, title, okText, note, done)
    local h = settings.ahHold[id]
    if not h then return end
    local left = math.max(0, h.qty - (h.sold or 0))
    F:Confirm({ title = title, itemID = id, qty = left, okText = okText, note = note,
        rows = { { L.AH_ROW_PAID, Money(h.qty > 0 and math.floor(h.cost / h.qty) or 0) } } }, nil, function()
        if F:HoldRemove(id, true) then Say(done:format(ItemName(id)), true) end
    end)
end
function F:MarkSold(id) AskDone(id, L.AH_SOLD_TITLE, L.AH_ACT_SOLD, L.AH_SOLD_NOTE, L.AH_SOLD_DONE) end
function F:WontSell(id) AskDone(id, L.AH_KEEP_TITLE, L.AH_ACT_KEEP, L.AH_KEEP_NOTE, L.AH_KEEP_DONE) end

-- Stop following something you bought (it leaves the panel; sale mails for it
-- are no longer matched).
function F:HoldRemove(id, quiet)
    if not settings.ahHold[id] then return false end
    settings.ahHold[id] = nil
    if not quiet then Say(L.AH_HOLD_DROPPED:format(ItemName(id))) end
    UpdateItem(id)
    F:Render()
    return true
end

---------------------------------------------------------------------------
-- "To use" tab: items you keep for yourself (recipes, first aid cloth...).
-- They leave the Post tab and the vendor sales and are never offered for sale.
---------------------------------------------------------------------------
function F:IsKept(id) return settings.ahKeep[id] ~= nil end

function F:KeepAdd(id)
    if not id or settings.ahKeep[id] then return false end
    local k = { t = time(), name = ItemName(id) }
    local h, v = settings.ahHold[id], ns.Vendor and settings.vdHold and settings.vdHold[id]
    if h then
        k.qty, k.cost, k.from = h.qty, h.cost, "hold"
        k.hold = h                       -- kept as it was, to sell again later
        settings.ahHold[id] = nil
    elseif v then
        k.qty, k.cost, k.from = v.qty, v.cost, "vhold"
        k.hold = v
        settings.vdHold[id] = nil
    end
    if k.name:find("^item:") and h and h.name then k.name = h.name end
    settings.ahKeep[id] = k
    Say(L.AH_KEEP_ADDED:format(ItemName(id)))
    UpdateItem(id)
    return true
end

-- out of the tab; resell = back where it came from (Post tab / vendor buys)
function F:KeepRemove(id, resell)
    local k = settings.ahKeep[id]
    if not k then return false end
    settings.ahKeep[id] = nil
    if resell and k.hold then
        if k.from == "vhold" then settings.vdHold[id] = k.hold else settings.ahHold[id] = k.hold end
        Say(L.AH_KEEP_RESELL_DONE:format(ItemName(id)))
    else
        Say(L.AH_KEEP_REMOVED:format(ItemName(id)))
    end
    UpdateItem(id)
    return true
end

---------------------------------------------------------------------------
-- Sort and group the rows of a tab.
-- Sort keys: default (the tab's own order), name, profit, price, qty, recent;
-- missing values go last. Group "type": the game's item type and, for trade
-- goods and recipes, its subtype (Cloth, Herb / Tailoring, First Aid...),
-- from C_Item.GetItemInfoInstant.
---------------------------------------------------------------------------
F.SORTS = { "default", "name", "profit", "price", "qty", "recent" }
F.GROUPS = { "none", "type" }
local SUBTYPED = { [7] = true, [9] = true }   -- trade goods, recipes: the subtype says the profession

local function SortValue(e, key)
    local r, h = e.r, e.h or (e.v and e.v.hold) or nil
    if key == "name" then return ItemName(e.itemID):lower() end
    if key == "profit" then return r and r.profit end
    if key == "price" then
        if r and r.maxPrice then return r.maxPrice end
        local lad = ladders[e.itemID]
        if lad and lad[1] then return lad[1].price end
        if h and (h.qty or 0) > 0 then return math.floor((h.cost or 0) / h.qty) end
        if e.m and e.m.mean then return e.m.mean end
        return nil
    end
    if key == "qty" then return (r and r.qty) or (h and h.qty) or (e.v and e.v.qty) or nil end
    if key == "recent" then return (h and h.time) or (e.v and e.v.t) or nil end
end
local ASC = { name = true, price = true }

function F:GroupOf(id)
    local _, itype, isub, _, _, classID, subID = Call("C_Item.GetItemInfoInstant", id)
    if not classID then return "~", L.AH_GROUP_OTHER end
    -- the game's own names (its language), the table only when the game gives none
    local cname = NonEmpty(itype) or (L.ITEM_CLASS and L.ITEM_CLASS[classID]) or L.AH_GROUP_OTHER
    if SUBTYPED[classID] and subID then
        local sname = NonEmpty(isub) or (L.ITEM_SUBCLASS and L.ITEM_SUBCLASS[classID] and L.ITEM_SUBCLASS[classID][subID])
        if sname and sname ~= cname then return cname .. " - " .. sname, cname .. " - " .. sname end
    end
    return cname, cname
end

-- list -> list sorted by the tab's key, with { kind = "group" } headers when grouped
-- Search inside a tab: the text typed in the box under the list (one per tab,
-- for this session). Matches part of the item's name (any case) or its ID.
local tabFilter = {}
function F:SetFilter(tab, text)
    text = type(text) == "string" and text:gsub("^%s+", ""):gsub("%s+$", "") or ""
    tabFilter[tab] = text ~= "" and text or nil
    offset = 0
    F:Render()
end
function F:Filter(tab) return tabFilter[tab] end

local function EntryName(e)
    local n = ItemName(e.itemID)
    if n:find("^item:") then
        local v = e.v or e.h or (settings.ahHold and settings.ahHold[e.itemID])
            or (settings.ahKeep and settings.ahKeep[e.itemID]) or (settings.ahIgnore and settings.ahIgnore[e.itemID])
        if type(v) == "table" and NonEmpty(v.name) then n = v.name end
    end
    return n
end

function F.FilterList(list, text)
    if not text or text == "" then return list end
    local q = text:lower()
    local out = {}
    for _, e in ipairs(list) do
        if e.itemID and (EntryName(e):lower():find(q, 1, true) or tostring(e.itemID) == q) then out[#out + 1] = e end
    end
    return out
end

function F:Arrange(list, tab)
    local key = settings.ahSort[tab] or "default"
    if key ~= "default" then
        for i, e in ipairs(list) do e.n0 = i end
        table.sort(list, function(a, b)
            local va, vb = SortValue(a, key), SortValue(b, key)
            if va == nil or vb == nil then
                if va ~= vb then return va ~= nil end
                return a.n0 < b.n0
            end
            if va == vb then return a.n0 < b.n0 end
            if ASC[key] then return va < vb end
            return va > vb
        end)
    end
    if settings.ahGroup ~= "type" or #list == 0 then return list end
    local groups, order = {}, {}
    for _, e in ipairs(list) do
        local gk, label = F:GroupOf(e.itemID)
        local g = groups[gk]
        if not g then g = { key = gk, label = label, items = {} }; groups[gk] = g; order[#order + 1] = g end
        g.items[#g.items + 1] = e
    end
    table.sort(order, function(a, b) return a.key:lower() < b.key:lower() end)
    local out = {}
    for _, g in ipairs(order) do
        out[#out + 1] = { kind = "group", label = g.label, n = #g.items }
        for _, e in ipairs(g.items) do out[#out + 1] = e end
    end
    return out
end

-- Sort / Group buttons: a menu with the choices (cycles when the game has no menus)
local function Choose(owner, title, keys, cur, labels, onPick)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle(title)
            for _, k in ipairs(keys) do
                root:CreateRadio(labels[k], function() return cur() == k end, function() onPick(k) end)
            end
        end)
        return
    end
    local now, nxt = cur(), keys[1]
    for i, k in ipairs(keys) do if k == now then nxt = keys[i % #keys + 1] end end
    onPick(nxt)
end

function F:SetSort(key)
    settings.ahSort[panelTab] = key
    offset = 0
    F:Render()
end

function F:SetGroup(key)
    settings.ahGroup = key
    offset = 0
    F:Render()
end

-- The action buttons under a row's texts (built once per row): small, each
-- with the game's icon for what it does. Which ones show depends on the row
-- (RowActs); "main" is the row's own button (Buy / Check / Restore).
local ACTS = {
    { key = "sell", icon = "Interface\\MoneyFrame\\UI-GoldIcon", text = "AH_ACT_SELL", tip = "AH_ACT_SELL_TIP",
        click = function(id) F:Post(id) end },
    { key = "search", icon = "Interface\\Common\\UI-Searchbox-Icon", text = "AH_ACT_SEARCH", tip = "AH_ACT_SEARCH_TIP",
        click = function(id) F:SearchAH(id) end },
    { key = "sold", icon = "Interface\\RaidFrame\\ReadyCheck-Ready", text = "AH_ACT_SOLD", tip = "AH_ACT_SOLD_TIP",
        click = function(id) F:MarkSold(id) end },
    { key = "keep", icon = "Interface\\RaidFrame\\ReadyCheck-NotReady", text = "AH_ACT_KEEP", tip = "AH_ACT_KEEP_TIP",
        click = function(id) F:WontSell(id) end },
    { key = "add", icon = "Interface\\Buttons\\UI-PlusButton-Up", text = "AH_ADD_LIST", tip = "AH_ACT_ADD_TIP",
        click = function(id) F:Ask("add", id) end },
    { key = "unwatch", icon = "Interface\\Buttons\\UI-MinusButton-Up", text = "AH_ACT_UNWATCH", tip = "AH_UNWATCH_TIP",
        click = function(id) F:Ask("unwatch", id) end },
    { key = "ignore", icon = "Interface\\Buttons\\UI-StopButton", text = "AH_ACT_IGNORE", tip = "AH_IGNORE_TIP",
        click = function(id) F:Ask("ignore", id) end },
    { key = "vremove", icon = "Interface\\Buttons\\UI-StopButton", text = "AH_ACT_REMOVE", tip = "VD_HOLD_TIP",
        click = function(id) F:Ask("vhold", id) end },
    { key = "use", icon = "Interface\\Buttons\\UI-GroupLoot-Pass-Up", text = "AH_ACT_USE", tip = "AH_ACT_USE_TIP",
        click = function(id) F:Ask("keep", id) end },
    { key = "resell", icon = "Interface\\MoneyFrame\\UI-GoldIcon", text = "AH_ACT_RESELL", tip = "AH_ACT_RESELL_TIP",
        click = function(id) F:Ask("resell", id) end },
    { key = "unkeep", icon = "Interface\\Buttons\\UI-StopButton", text = "AH_ACT_REMOVE", tip = "AH_ACT_UNKEEP_TIP",
        click = function(id) F:Ask("unkeep", id) end },
}
F.ACTS = ACTS

-- Left to right, by kind of row (every tab has Search AH).
local function RowActs(e)
    local k = e.kind
    if k == "hold" then return { "sell", "search", "sold", "use", "keep" } end
    if k == "vhold" then return { "search", "use", "vremove" } end
    if k == "keep" then
        if e.v and e.v.hold then return { "search", "resell", "unkeep" } end
        return { "search", "unkeep" }
    end
    if k == "ignored" then return { "main", "search" } end
    local t = { "main", "search" }
    if k ~= "vendor" then t[#t + 1] = F:IsWatched(e.itemID) and "unwatch" or "add" end
    t[#t + 1] = "ignore"
    return t
end
F.RowActs = RowActs

function F:ActionLine(row, i)
    local a = CreateFrame("Frame", nil, row)
    a:SetHeight(20)
    a:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 44, 6)
    a:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    for _, d in ipairs(ACTS) do
        local b = CreateFrame("Button", nil, a, "UIPanelButtonTemplate")
        b.themeAct = true   -- Theme: edge so it reads as a button on the row's color
        b:SetHeight(20)
        if b.SetNormalFontObject then b:SetNormalFontObject(GameFontHighlightSmall) end
        if b.SetDisabledFontObject then b:SetDisabledFontObject(GameFontDisableSmall) end
        b:SetText("|T" .. d.icon .. ":12:12:0:0|t " .. L[d.text])
        local fs = b.GetFontString and b:GetFontString()
        local w = fs and tonumber(fs:GetStringWidth()) or 0
        b:SetWidth(math.max(70, math.floor(w + 22)))
        b.natW = b:GetWidth()
        b:SetScript("OnClick", function()
            local e = rowEntry[i]
            if e then GameTooltip:Hide(); d.click(e.itemID) end
        end)
        b:SetScript("OnEnter", function(self)
            local e = rowEntry[i]
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L[d.text], 1, 1, 1)
            local tip = (d.key == "search" and e and e.kind ~= "hold") and L.AH_ACT_SEARCH_ANY_TIP or L[d.tip]
            GameTooltip:AddLine(tip, nil, nil, nil, true)
            if d.key == "search" and a.under then GameTooltip:AddLine(L.AH_ACT_SEARCH_UNDER, 1, 0.82, 0, true) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        a[d.key] = b
    end
    a:Hide()
    return a
end

-- Action line of a bought item: Sell tab (only with it in the bags), Search AH
-- (gold when the market is under your cost: look again), Sold, Won't sell.
function F:HoldActions(row, e, bag, under)
    local a = row.acts
    a.sell:SetEnabled(bag > 0)
    a.under = under
end

-- Shows the row's buttons (RowActs) side by side on its action line; the row's
-- own button (when its kind uses one) goes first.
function F:RowActions(row, e)
    local a = row.acts
    local on, list = {}, {}
    for _, k in ipairs(RowActs(e)) do
        if k == "main" then
            if row.btn:IsShown() then
                local fs = row.btn.GetFontString and row.btn:GetFontString()
                local w = fs and tonumber(fs:GetStringWidth()) or 0
                row.btn:SetSize(math.max(70, math.floor(w + 22)), 20)
                list[#list + 1] = row.btn
            end
        else
            on[k] = true
            list[#list + 1] = a[k]
        end
    end
    -- too many for the row (Post tab in ptBR overflowed, 2026-12-11): equal widths that fit
    local need, room = 5 * (#list - 1), tonumber(a:GetWidth()) or 0
    for _, b in ipairs(list) do need = need + (rawget(b, "natW") or tonumber(b:GetWidth()) or 0) end
    local fit = room > 0 and need > room and math.floor((room - 5 * (#list - 1)) / #list) or nil
    for _, b in ipairs(list) do
        local nw = rawget(b, "natW")
        if fit then b:SetWidth(fit) elseif nw then b:SetWidth(nw) end
    end
    -- aligned to the right, same order left to right
    local prev
    for i = #list, 1, -1 do
        local b = list[i]
        b:ClearAllPoints()
        if prev then b:SetPoint("RIGHT", prev, "LEFT", -5, 0) else b:SetPoint("RIGHT", a, "RIGHT", 0, 0) end
        prev = b
    end
    for _, d in ipairs(ACTS) do a[d.key]:SetShown(on[d.key] or false) end
    if e.kind ~= "hold" then a.under = nil end
    a.search:SetEnabled(not searching)
    local fs = a.search:GetFontString()
    if fs then
        if a.under then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(1, 1, 1) end
    end
end

function F:Render()
    if not panel or not panel:IsShown() then return end
    local list = Entries()
    -- selected tab: lit, gold text and a gold bar under it; the others dimmed
    for k, b in pairs(panel.tabs) do
        local on = k == panelTab
        if rawget(b, "real") then
            pcall(on and PanelTemplates_SelectTab or PanelTemplates_DeselectTab, b)
        else
            if on then b:LockHighlight() else b:UnlockHighlight() end
            b.sel:SetShown(on)
            b:SetAlpha(on and 1 or 0.65)
            local fs = b.GetFontString and b:GetFontString()
            if fs then
                if on then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(0.75, 0.75, 0.75) end
            end
        end
    end
    offset = math.max(0, math.min(offset, #list - 1))
    panel.status:SetText(Status())
    local left = F:ScanLeft()
    panel.scan:SetText(left > 0 and L.AH_SCAN_IN:format(math.ceil(left / 60)) or L.AH_SCAN)
    panel.scan:SetEnabled(left <= 0 and not scanning and not quick)
    panel.quick:SetEnabled(not quick and not scanning)
    panel.empty:SetShown(#list == 0)
    local mktReady = ns.Market and ns.Market:Ready()
    panel.empty:SetText(panelTab == "list" and L.AH_LIST_EMPTY or panelTab == "ignored" and L.AH_IGNORE_EMPTY
        or panelTab == "market" and (mktReady and L.AH_MKT_EMPTY or L.AH_MKT_NEED)
        or panelTab == "vendor" and L.VD_EMPTY or panelTab == "post" and L.AH_POST_EMPTY
        or panelTab == "keep" and L.AH_KEEP_EMPTY or L.AH_EMPTY)
    if panelTab == "market" then
        panel.watch:SetText(L.AH_MKT_SEARCH)
        panel.watch:SetEnabled(mktReady and not searching and not quick and true or false)
    elseif panelTab == "vendor" then
        panel.watch:SetText(L.VD_SCAN)
        panel.watch:SetEnabled(not searching and not quick and not scanning)
    else
        panel.watch:SetText(L.AH_WATCH)
        panel.watch:SetEnabled(true)
    end
    local nIgn = 0
    for _ in pairs(settings.ahIgnore) do nIgn = nIgn + 1 end
    panel.tabs.ignored:SetText(nIgn > 0 and L.AH_TAB_IGNORED_N:format(nIgn) or L.AH_TAB_IGNORED)
    local nPost = F:ToPost()
    panel.tabs.post:SetText(nPost > 0 and L.AH_TAB_POST_N:format(nPost) or L.AH_TAB_POST)
    if rawget(panel.tabs.post, "real") and PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, panel.tabs.post, 0, panel.tabW) end
    if rawget(panel.tabs.ignored, "real") and PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, panel.tabs.ignored, 0, panel.tabW) end
    panel.gold:SetText(Money(Call("GetMoney") or 0))
    panel.unit:Refresh()
    panel.budget:Refresh()
    -- busy: only the goblin, the progress and Stop
    local busy = F:Busy()
    for _, b in ipairs({ panel.quick, panel.scan, panel.watch, panel.list }) do b:SetShown(not busy) end
    for _, b in pairs(panel.tabs) do b:SetShown(not busy) end
    panel.stop:SetShown(busy)
    panel.goblin:SetShown(busy)
    local shown = ROWS
    local filterable = panelTab == "market" or panelTab == "list" or panelTab == "scan"
    panel.show:SetShown(filterable and not busy)
    for k, rb in pairs(panel.showRadio) do rb:SetChecked((k == "flips") == (settings.ahOnlyFlips and true or false)) end
    if filterable and settings.ahOnlyFlips and not busy then
        local only = {}
        -- My list: what you bought (to post) stays, then the flips;
        -- Whole AH / Popular: only the flips
        for _, e in ipairs(list) do
            if e.r or (e.kind == "hold" and panelTab == "list") then only[#only + 1] = e end
        end
        if #list > 0 then panel.empty:SetText(L.AH_ONLY_NONE) end   -- (else the tab's own empty text)
        list = only
        offset = math.max(0, math.min(offset, #list - 1))
        panel.empty:SetShown(#list == 0)
    end
    if busy then
        -- the finds as they come (only what you can buy now), the goblin under them
        panel.goblin.text:SetText(Status())
        local finds = {}
        for _, e in ipairs(list) do
            if e.r and e.kind ~= "hold" then finds[#finds + 1] = e end
        end
        list, shown = finds, BUSY_ROWS
        offset = math.max(0, math.min(offset, #list - shown))
        panel.empty:SetText(L.AH_BUSY_NONE)
        panel.empty:SetShown(#list == 0)
    end
    -- search inside the tab (the box beside Sort / Group)
    local ft = tabFilter[panelTab]
    if panel.filter and panel.filter:GetText() ~= (ft or "") and not (panel.filter.HasFocus and panel.filter:HasFocus()) then
        panel.filter:SetText(ft or "")
    end
    if ft then
        local had = #list > 0
        list = F.FilterList(list, ft)
        offset = math.max(0, math.min(offset, #list - 1))
        if had and #list == 0 then panel.empty:SetText(L.AH_FILTER_NONE:format(ft)) end
        panel.empty:SetShown(#list == 0)
    end
    -- sort / group (the tab's choice; not while busy: the finds come as they come)
    panel.sortBtn:SetText(L.AH_SORT_BY:format(L.AH_SORTS[settings.ahSort[panelTab] or "default"]))
    panel.groupBtn:SetText(L.AH_GROUP_BY:format(L.AH_GROUPS[settings.ahGroup or "none"]))
    panel.arrange:SetShown(not busy)
    if not busy then list = F:Arrange(list, panelTab) end
    -- every item row is tall (its buttons on a line of their own), group headers
    -- short: as many rows as fit in the box, scrolling stops when the last one is in view
    local function H(e) return e.kind == "group" and GROUP_H or HOLD_H end
    if not busy then
        local room = BOX_ROOM
        local tail, used = 0, 0
        for k = #list, 1, -1 do
            used = used + H(list[k])
            if used > room then break end
            tail = tail + 1
        end
        offset = math.max(0, math.min(offset, #list - tail))
        shown, used = 0, 0
        for k = offset + 1, #list do
            used = used + H(list[k])
            if used > room or shown >= ROWS then break end
            shown = shown + 1
        end
    end
    local y = 0
    for i = 1, ROWS do
        local row, e = rows[i], (i <= shown) and list[i + offset] or nil
        rowEntry[i] = e
        if e and e.kind == "group" then
            -- group header: the type's name and how many items, no icon / buttons
            row:Show()
            row:SetHeight(GROUP_H)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", panel.box, "TOPLEFT", 4, -4 - y)
            y = y + GROUP_H
            for _, f in ipairs({ row.icon, row.iconBorder, row.name, row.line, row.btn, row.add, row.inList, row.ign, row.acts }) do f:Hide() end
            row.head:SetText(L.AH_GROUP_HEAD:format(e.label, e.n))
            row.head:Show()
            row.headBar:Show()
        elseif not e then
            row:Hide()
        else
            row:Show()
            row.head:Hide()
            row.headBar:Hide()
            for _, f in ipairs({ row.icon, row.iconBorder, row.name, row.line }) do f:Show() end
            local tall = not busy   -- (busy: compact rows above the goblin)
            row:SetHeight(tall and HOLD_H or ROW_H)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", panel.box, "TOPLEFT", 4, -4 - y)
            y = y + (tall and HOLD_H or ROW_H)
            row.iconBorder:ClearAllPoints()
            if tall then row.iconBorder:SetPoint("TOPLEFT", 5, -6) else row.iconBorder:SetPoint("LEFT", 5, 0) end
            row.acts:SetShown(tall)
            row.icon:SetTexture(Call("C_Item.GetItemIconByID", e.itemID) or 134400)
            local qc = QualityColor(e.itemID)
            row.iconBorder:SetColorTexture(qc[1], qc[2], qc[3], 0.9)
            row.name:SetTextColor(qc[1], qc[2], qc[3])
            row.btn:Show()
            -- compact rows (busy): "+ List" and "x" on the right; tall rows: the action line
            local showAdd = not tall and (panelTab == "scan" or panelTab == "market")
            local watched = showAdd and F:IsWatched(e.itemID)
            row.add:SetShown(showAdd and not watched)
            row.inList:SetShown(showAdd and watched)
            -- "x": what it does (XAction); on tall rows only bought items keep it (remove / ignore menu)
            row.xAction = XAction(e)
            row.ign:SetShown(row.xAction ~= nil and (not tall or row.xAction == "hold"))
            if e.kind == "vendor" or e.kind == "vhold" then
                ns.Vendor:Row(row, e)
            elseif e.kind == "market" then
                local m, r = e.m, e.r
                row.name:SetText(ItemName(e.itemID))
                if r then
                    row.line:SetText(BulkTag(r) .. L.AH_BUY_LINE:format(r.qty, Money(r.maxPrice), Money(r.resale),
                        Money(r.profit), math.floor(r.pct + 0.5)))
                    row.btn:SetText(L.AH_BUY)
                    row.btn:SetEnabled(not quote)
                else
                    local now = (m.cur and m.age <= 1) and Money(m.cur) or "?"
                    local tag = m.bargain and ("|cff40ff40" .. L.AH_MKT_BARGAIN:format(math.floor(m.drop * 100 + 0.5)) .. "|r ") or ""
                    row.line:SetText(tag .. L.AH_MKT_LINE:format(m.days, ns.Market.WINDOW, math.floor(m.qty + 0.5), Money(m.mean), now))
                    row.btn:SetText(L.AH_MKT_CHECK)
                    row.btn:SetEnabled(not searching and not quick)
                end
            elseif e.kind == "keep" then
                local v = e.v
                local nm = ItemName(e.itemID)
                if nm:find("^item:") and NonEmpty(v.name) then nm = v.name end
                row.name:SetText(nm)
                local bag = BagCount(e.itemID)
                local when = date("%d/%m", v.t or 0)
                if (v.qty or 0) > 0 then
                    row.line:SetText(L.AH_KEEP_LINE_BOUGHT:format(v.qty, Money(v.cost or 0), when, bag))
                else
                    row.line:SetText(L.AH_KEEP_LINE:format(when, bag))
                end
                row.btn:Hide()
            elseif e.kind == "ignored" then
                local nm = ItemName(e.itemID)
                if nm:find("^item:") and NonEmpty(e.v.name) then nm = e.v.name end
                row.name:SetText(nm)
                row.line:SetText(L.AH_IGNORED_LINE:format(date("%d/%m %H:%M", e.v.t or 0)))
                row.btn:SetText(L.AH_UNIGNORE)
                row.btn:SetEnabled(true)
            elseif e.kind == "watch" then
                local ladder = ladders[e.itemID]
                row.name:SetText(ItemName(e.itemID))
                if ladder and ladder[1] then
                    row.line:SetText(L.AH_WATCH_LINE:format(Money(ladder[1].price), ladder[1].qty, #ladder))
                else
                    row.line:SetText(L.AH_WATCH_NODATA)
                end
                row.btn:Hide()
            elseif e.kind == "hold" then
                local h = e.h
                local bag = BagCount(e.itemID)
                local price, under = F:PostPrice(e.itemID)
                local per = h.qty > 0 and math.floor(h.cost / h.qty) or 0
                local nm = ItemName(e.itemID)
                if nm:find("^item:") and NonEmpty(h.name) then nm = h.name end
                if not NonEmpty(h.name) and not nm:find("^item:") then h.name = nm end   -- sale mails match by name
                row.name:SetText(nm)
                local left = h.qty - (h.posted or 0) - (h.sold or 0)
                if bag > 0 then
                    row.line:SetText(L.AH_HOLD_LINE:format(h.qty, Money(per), bag, Money(price))
                        .. (under and (" " .. L.AH_UNDER) or ""))
                else
                    -- nothing to post: either on sale already or still in the mailbox
                    row.line:SetText(((h.posted or 0) > 0 and left <= 0)
                        and L.AH_HOLD_POSTED:format(h.posted, h.qty, h.sold or 0)
                        or L.AH_HOLD_MAIL:format(h.qty, Money(per)))
                end
                -- the buttons go on their own line under the texts
                row.btn:Hide()
                F:HoldActions(row, e, bag, under)
            else
                local r = e.r
                row.name:SetText(ItemName(e.itemID))
                row.line:SetText(BulkTag(r) .. L.AH_BUY_LINE:format(r.qty, Money(r.maxPrice), Money(r.resale),
                    Money(r.profit), math.floor(r.pct + 0.5)))
                row.btn:SetText(L.AH_BUY)
                row.btn:SetEnabled(not quote)
            end
            if tall then F:RowActions(row, e) else row.btn:SetSize(70, 22) end
            LayoutRow(row)
        end
    end
    panel.more:SetText(#list > shown and L.AH_ROWS:format(offset + 1, math.min(#list, offset + shown), #list) or "")
    panel.bar:Update(#list, shown, offset)
end

-- Hover: the game's item tooltip plus the prices the addon knows.
function F:RowTooltip(owner, e)
    if not e or e.kind == "group" then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if GameTooltip.SetItemByID then GameTooltip:SetItemByID(e.itemID) else GameTooltip:SetText(ItemName(e.itemID)) end
    local ladder = ladders[e.itemID]
    local usual = settings.ahPrice[e.itemID]
    GameTooltip:AddLine(" ")
    if usual and usual.p then GameTooltip:AddDoubleLine(L.AH_TIP_USUAL, Money(usual.p), 1, 0.82, 0, 1, 1, 1) end
    if ladder and ladder[1] then
        GameTooltip:AddLine(L.AH_TIP_LADDER, 1, 0.82, 0)
        for k = 1, math.min(#ladder, 6) do
            GameTooltip:AddDoubleLine(Money(ladder[k].price), "x" .. ladder[k].qty, 1, 1, 1, 0.8, 0.8, 0.8)
        end
        if #ladder > 6 then GameTooltip:AddLine(L.AH_TIP_MORE:format(#ladder - 6), 0.6, 0.6, 0.6) end
    end
    local mi = ns.Market and ns.Market:Info(e.itemID)
    if mi then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.AH_TIP_AUCTIONATOR, 1, 0.82, 0)
        GameTooltip:AddDoubleLine(L.AH_TIP_DAYS, mi.days .. "/" .. ns.Market.WINDOW, 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.AH_TIP_LISTED, tostring(math.floor(mi.qty + 0.5)), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.AH_TIP_MEAN, Money(mi.mean), 1, 1, 1, 1, 1, 1)
    end
    local r = e.r
    if ns.Vendor and (e.kind == "vendor" or e.kind == "vhold") then
        ns.Vendor:Tooltip(e)
        r = nil
    end
    if r then
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine(L.AH_TIP_COST, Money(r.cost), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.AH_TIP_NET, Money(r.net), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.AH_TIP_DEPOSIT, Money(r.deposit), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine(L.AH_TIP_PROFIT, Money(r.profit), 1, 0.82, 0, 0.25, 1, 0.25)
        if BulkTag(r) ~= "" then GameTooltip:AddLine(L.AH_BULK_TIP, 1, 0.82, 0, true) end
    end
    GameTooltip:Show()
end

-- Other addons dock things on the right side of the Auction House too
-- (ProfessionShoppingList: side tabs and its window; Auctionator: item history).
-- The panel goes right after the last one that is shown there, so nothing
-- overlaps. Found at run time by their global names; none of them is needed.
local DOCKED = { "PSLTrackingWindow", "AuctionHouseFrameTabSideBar", "AuctionatorItemHistoryFrame" }
local function DockX(ahf)
    local edge = ahf:GetRight()
    if not edge then return 4 end
    local right = edge
    local function Take(f)
        if not (f and f ~= panel and f.IsVisible and f:IsVisible() and f.GetLeft) then return end
        local l, r = f:GetLeft(), f:GetRight()
        -- only what starts at the AH's right edge (a window moved elsewhere is not in the way)
        if l and r and l >= edge - 40 and l <= right + 12 and r > right then right = r end
    end
    for _, name in ipairs(DOCKED) do
        local f = _G[name]
        Take(f)
        if f and type(f.Tabs) == "table" then
            for _, t in pairs(f.Tabs) do if type(t) == "table" then Take(t) end end
        end
    end
    return math.floor(right - edge + 0.5) + 4
end

local hooked = {}
local Anchor
-- when one of them shows or hides, the panel moves along (hooks only add, never replace)
local function HookDocked()
    for _, name in ipairs(DOCKED) do
        local f = _G[name]
        if f and not hooked[f] and f.HookScript then
            hooked[f] = true
            local again = function() if panel and panel:IsShown() then Anchor() end end
            f:HookScript("OnShow", again)
            f:HookScript("OnHide", again)
        end
    end
end

function F:ResetPanel()
    settings.ahPanelPos = nil
    Anchor()
    Say(L.AH_PANEL_RESET)
end

Anchor = function()
    if not panel then return end
    HookDocked()
    panel:ClearAllPoints()
    -- docked to the AH only while it is open; otherwise a window of its own (the
    -- "Auctions" tab of the Trader window, Hub.lua), where the Trader window is
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
        panel:SetParent(AuctionHouseFrame)
        local pos = settings.ahPanelPos   -- moved by the player: kept beside the AH where he left it
        if pos then
            panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", pos.x, pos.y)
        else
            panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", DockX(AuctionHouseFrame), 0)
        end
    else
        panel:SetParent(UIParent)
        panel:SetFrameStrata("DIALOG")   -- a window of its own: above the others
        local at = ns.Hub and ns.Hub.At and ns.Hub:At()
        if at then panel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", at[1], at[2])
        else panel:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end
    end
end

-- Money typed in three boxes, gold / silver / copper, each with its coin
-- (like the game's money input). get() -> copper; set(copper) when Enter is
-- pressed or the focus leaves. Boxes named <name>Gold / Silver / Copper.
local COINS = { { "Gold", "Interface\\MoneyFrame\\UI-GoldIcon", 10000, 52, 9999999 },
    { "Silver", "Interface\\MoneyFrame\\UI-SilverIcon", 100, 30, 99 },
    { "Copper", "Interface\\MoneyFrame\\UI-CopperIcon", 1, 30, 99 } }
-- InputBoxTemplate draws its left edge 5 px outside the frame: the text area
-- is inset on the right by the same amount, so centered digits sit in the
-- middle of what you see; boxes and coins spaced so the edges don't touch
local BOX_ART, COIN_GAP, BOX_GAP = 5, 4, 14

local function MoneyBox(parent, name, get, set, tip)
    local m = CreateFrame("Frame", name, parent)
    m:SetSize(10, 18)
    m.boxes = {}
    local function Value()
        local v, any = 0, false
        for i, c in ipairs(COINS) do
            local n = tonumber(m.boxes[i]:GetText() or "")
            if n then any = true; v = v + math.min(n, c[5]) * c[3] end
        end
        return any and v or 0
    end
    local function Commit()
        local v = Value()
        if v ~= (get() or 0) then set(v) end
        m:Refresh()
    end
    local prev, width = nil, 0
    for i, c in ipairs(COINS) do
        local b = CreateFrame("EditBox", name .. c[1], m, "InputBoxTemplate")
        b:SetSize(c[4], 20)
        b:SetAutoFocus(false)
        if b.SetNumeric then b:SetNumeric(true) end
        b:SetMaxLetters(i == 1 and 7 or 2)
        b:SetJustifyH("CENTER")
        if b.SetTextInsets then b:SetTextInsets(0, BOX_ART, 0, 0) end
        if prev then b:SetPoint("LEFT", prev, "RIGHT", BOX_GAP, 0) else b:SetPoint("LEFT", m, "LEFT", BOX_ART, 0) end
        local icon = m:CreateTexture(nil, "ARTWORK")
        icon:SetSize(14, 14)
        icon:SetTexture(c[2])
        icon:SetPoint("LEFT", b, "RIGHT", COIN_GAP, 0)
        b.coin = icon
        b:SetScript("OnEnterPressed", function(self) Commit(); self:ClearFocus() end)
        b:SetScript("OnEditFocusLost", function() Commit() end)
        b:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        -- typing in a coin: the empty smaller coins become 0 (1 gold -> 1 / 0 / 0)
        b:SetScript("OnTextChanged", function(self, user)
            if not user or (self:GetText() or "") == "" then return end
            for j = i + 1, #COINS do
                local nb = m.boxes[j]
                if nb and (nb:GetText() or "") == "" then nb:SetText("0") end
            end
        end)
        b:SetScript("OnTabPressed", function()
            local nb = m.boxes[i % #COINS + 1]
            if nb then nb:SetFocus() end
        end)
        if tip then
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(tip, 1, 1, 1, 1, true)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        m.boxes[i] = b
        width = width + (prev and BOX_GAP or BOX_ART) + c[4] + COIN_GAP + 14
        prev = icon
    end
    m:SetWidth(width)
    -- show the saved value (empty boxes for 0), unless one is being typed in
    function m:Refresh()
        for _, b in ipairs(self.boxes) do if b:HasFocus() then return end end
        local v = get() or 0
        local started = false   -- from the first coin with a value on, the smaller ones show 0
        for i, c in ipairs(COINS) do
            local n = math.floor(v / c[3])
            if i > 1 then n = n % 100 end
            if n > 0 then started = true end
            self.boxes[i]:SetText((v > 0 and started) and tostring(n) or "")
        end
    end
    function m:Value() return Value() end
    -- missing value: the boxes' own borders turn red until filled
    function m:Warn(on)
        self.warned = on and true or false
        for _, b in ipairs(self.boxes) do
            for _, t in ipairs({ rawget(b, "Left"), rawget(b, "Middle"), rawget(b, "Right") }) do
                if t.SetVertexColor then t:SetVertexColor(1, on and 0.25 or 1, on and 0.25 or 1) end
            end
        end
    end
    return m
end
F.MoneyBox = MoneyBox

-- Searches need both limits typed first (max per buy, profit per item):
-- false + the boxes marked red and a message when one is missing.
function F:NeedLimits()
    local spend, unit = (settings.ahMaxSpend or 0) > 0, (settings.ahMinUnit or 0) > 0
    if panel and panel.budget then
        panel.budget:Warn(not spend)
        panel.unit:Warn(not unit)
    end
    if spend and unit then return true end
    Say(L.AH_NEED_LIMITS)
    if panel and panel.status then panel.status:SetText("|cffff4040" .. L.AH_NEED_LIMITS .. "|r") end
    local box = (not spend and panel and panel.budget) or (panel and panel.unit)
    if box and box.boxes then box.boxes[(not spend) and 1 or 2]:SetFocus() end
    return false
end

local function BuildPanel()
    panel = CreateFrame("Frame", "MilkshaksonTraderAH", AuctionHouseFrame or UIParent, "BackdropTemplate")
    panel:SetSize(PW, PH)
    panel:SetFrameStrata("DIALOG")   -- above other windows while open (the Trader window, Hub.lua)
    panel:SetToplevel(true)
    if panel.SetBackdrop then
        panel:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        panel:SetBackdropColor(0, 0, 0, 0.88)
    end
    if ns.Theme then ns.Theme:Skin(panel, "window", 240) end
    panel:EnableMouse(true)
    -- drag it anywhere (it stays beside the AH where you leave it); Options: back to automatic
    panel:SetMovable(true)
    if MilkshaksonUI and MilkshaksonUI.Fit then MilkshaksonUI:Fit(panel) end
    panel:SetClampedToScreen(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local ahf = AuctionHouseFrame
        local l, t = self:GetLeft(), self:GetTop()
        if ahf and l and t and ahf:GetRight() and ahf:GetTop() then
            settings.ahPanelPos = { x = math.floor(l - ahf:GetRight() + 0.5), y = math.floor(t - ahf:GetTop() + 0.5) }
        end
        Anchor()
    end)
    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText(L.AH_TITLE)
    if ns.Theme then ns.Theme:Skin(title, "title") end
    panel.titleText = title      -- the "Waylaid crates" main tab changes it (Crates.lua)
    -- close (the panel can also be open without the AH: /tr ah, Options)
    panel.close, panel.gear, panel.theme = ns:TitleBar(panel, "MilkshaksonTraderAHClose")
    panel.close:SetScript("OnClick", function() panel:Hide() end)
    panel.quick = CreateFrame("Button", "MilkshaksonTraderAHQuick", panel, "UIPanelButtonTemplate")
    panel.quick:SetSize((PW - 26) / 2, 22)
    panel.quick:SetPoint("TOPLEFT", 10, -30)
    panel.quick:SetText(L.AH_QUICK)
    panel.quick:SetScript("OnClick", function() if F:NeedLimits() then F:QuickScan() end end)
    panel.quick:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.AH_QUICK_TIP, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    panel.quick:SetScript("OnLeave", function() GameTooltip:Hide() end)
    panel.scan = CreateFrame("Button", "MilkshaksonTraderAHScan", panel, "UIPanelButtonTemplate")
    panel.scan:SetSize((PW - 26) / 2, 22)
    panel.scan:SetPoint("LEFT", panel.quick, "RIGHT", 6, 0)
    panel.scan:SetScript("OnClick", function() if F:NeedLimits() then F:Scan() end end)
    panel.watch = CreateFrame("Button", "MilkshaksonTraderAHWatch", panel, "UIPanelButtonTemplate")
    panel.watch:SetSize((PW - 26) / 2, 22)
    panel.watch:SetPoint("TOPLEFT", 10, -56)
    panel.watch:SetText(L.AH_WATCH)
    panel.watch:SetScript("OnClick", function()
        if not F:NeedLimits() then return end
        if panelTab == "market" then F:SearchMarket()
        elseif panelTab == "vendor" then ns.Vendor:Scan()
        else F:SearchWatch() end
    end)
    panel.list = CreateFrame("Button", "MilkshaksonTraderAHList", panel, "UIPanelButtonTemplate")
    panel.list:SetSize((PW - 26) / 2, 22)
    panel.list:SetPoint("LEFT", panel.watch, "RIGHT", 6, 0)
    panel.list:SetText(L.AH_WATCH_EDIT)
    panel.list:SetScript("OnClick", function() F:ToggleWatchFrame() end)
    panel.status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.status:SetPoint("TOPLEFT", 12, -84)
    panel.status:SetPoint("RIGHT", -12, 0)
    panel.status:SetJustifyH("LEFT")
    -- gold in the title bar, next to the gear
    panel.gold = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.gold:SetPoint("RIGHT", panel.theme, "LEFT", -10, 0)
    -- your limits (both needed before a search): money per buy and profit per
    -- item, one per line, labels left and the gold/silver/copper boxes in one column
    local spend = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    spend:SetPoint("TOPLEFT", 12, -108)
    spend:SetText(L.AH_SPEND)
    local unitLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    unitLabel:SetPoint("TOPLEFT", 12, -132)
    unitLabel:SetText(L.AH_UNIT)
    panel.budget = MoneyBox(panel, "MilkshaksonTraderAHBudget",
        function() return settings.ahMaxSpend end,
        function(v) F:SetBudget(v); panel.budget:Warn(false) end, L.AH_SPEND_TIP)
    panel.budget:SetPoint("LEFT", spend, "LEFT", LIMIT_X, 0)
    panel.unit = MoneyBox(panel, "MilkshaksonTraderAHUnit",
        function() return settings.ahMinUnit end,
        function(v) settings.ahMinUnit = math.max(0, v); panel.unit:Warn(false); F:Reevaluate() end, L.AH_UNIT_TIP)
    panel.unit:SetPoint("LEFT", unitLabel, "LEFT", LIMIT_X, 0)
    panel.tabs = {}
    local TAB_W = math.floor((PW - 20 - 24) / 7)
    panel.tabW = TAB_W
    -- real tabs (the game's top tab template) sitting on the list box; plain
    -- buttons with a gold bar if this client has no such template
    local function Tab(key, label, x)
        local name = "MilkshaksonTraderAHTab" .. key
        local tpl = PanelTemplates_SelectTab and C_XMLUtil and C_XMLUtil.GetTemplateInfo
            and C_XMLUtil.GetTemplateInfo("PanelTopTabButtonTemplate")
        local b = tpl and CreateFrame("Button", name, panel, "PanelTopTabButtonTemplate")
        local real = b and rawget(b, "LeftActive") ~= nil
        if not real then
            b = b or CreateFrame("Button", name, panel, "UIPanelButtonTemplate")
            b:SetSize(TAB_W, 22)
            b:SetPoint("TOPLEFT", x, -152)
        else
            b:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", x, TOP_Y + 4)   -- on the box's top border
            b.real = true
        end
        b:SetText(label)
        if rawget(b, "real") and PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 0, TAB_W) end
        b:SetScript("OnClick", function() F:SetTab(key) end)
        b.sel = b:CreateTexture(nil, "OVERLAY")
        b.sel:SetColorTexture(1, 0.82, 0, 1)
        if ns.Theme then ns.Theme:Skin(b.sel, "accent", 1) end
        b.sel:SetHeight(3)
        b.sel:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 3, 1)
        b.sel:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", -3, 1)
        b.sel:Hide()
        panel.tabs[key] = b
    end
    Tab("scan", L.AH_TAB_SCAN, 10)
    Tab("market", L.AH_TAB_MARKET, 10 + (TAB_W + 4))
    Tab("vendor", L.AH_TAB_VENDOR, 10 + (TAB_W + 4) * 2)
    Tab("list", L.AH_TAB_LIST, 10 + (TAB_W + 4) * 3)
    Tab("post", L.AH_TAB_POST, 10 + (TAB_W + 4) * 4)
    Tab("keep", L.AH_TAB_KEEP, 10 + (TAB_W + 4) * 5)
    Tab("ignored", L.AH_TAB_IGNORED, 10 + (TAB_W + 4) * 6)
    panel.msg = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.msg:SetPoint("BOTTOMLEFT", 12, 10)
    panel.msg:SetPoint("RIGHT", -12, 0)
    panel.msg:SetJustifyH("LEFT")
    panel.msg:SetTextColor(1, 0.82, 0)
    -- the list: a bordered box with striped rows
    local box = CreateFrame("Frame", "MilkshaksonTraderAHBox", panel, "BackdropTemplate")
    box:SetPoint("TOPLEFT", 8, TOP_Y + 6)
    box:SetPoint("BOTTOMRIGHT", -8, FOOT)
    if box.SetBackdrop then
        box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10,
            insets = { left = 2, right = 2, top = 2, bottom = 2 } })
        box:SetBackdropColor(0.03, 0.03, 0.04, 0.85)
        if ns.Theme then ns.Theme:Skin(box, "box") end
        box:SetBackdropBorderColor(0.45, 0.45, 0.5, 0.9)
    end
    panel.box = box
    panel.empty = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.empty:SetPoint("TOPLEFT", 10, -10)
    panel.empty:SetPoint("RIGHT", -10, 0)
    panel.empty:SetJustifyH("LEFT")
    panel.empty:SetText(L.AH_EMPTY)
    panel.more = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.more:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", -4, -3)
    panel.more:SetJustifyH("RIGHT")
    -- Show: All / Only opportunities (Popular and My list)
    panel.show = CreateFrame("Frame", nil, panel)
    panel.show:SetSize(260, 18)
    panel.show:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -1)
    local showLabel = panel.show:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    showLabel:SetPoint("LEFT", 0, 0)
    showLabel:SetText(L.AH_SHOW)
    panel.showRadio = {}
    local prev = showLabel
    for _, o in ipairs({ { "all", L.AH_SHOW_ALL }, { "flips", L.AH_SHOW_FLIPS } }) do
        local rb = CreateFrame("CheckButton", nil, panel.show, "UIRadioButtonTemplate")
        rb:SetSize(16, 16)
        rb:SetPoint("LEFT", prev, "RIGHT", 8, 0)
        local t = panel.show:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t:SetPoint("LEFT", rb, "RIGHT", 2, 0)
        t:SetText(o[2])
        local key = o[1]
        rb:SetScript("OnClick", function()
            settings.ahOnlyFlips = key == "flips"
            offset = 0
            F:Render()
        end)
        panel.showRadio[key] = rb
        prev = t
    end
    -- Sort by / Group by (each tab keeps its own sort; the grouping is for all tabs)
    panel.arrange = CreateFrame("Frame", nil, panel)
    panel.arrange:SetSize(PW - 24, 22)
    panel.arrange:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -21)
    local function Pick(name, w, onClick)
        local b = CreateFrame("Button", name, panel.arrange, "UIPanelButtonTemplate")
        b:SetSize(w, 20)
        if b.SetNormalFontObject then b:SetNormalFontObject(GameFontHighlightSmall) end
        b:SetScript("OnClick", onClick)
        return b
    end
    panel.sortBtn = Pick("MilkshaksonTraderAHSort", 170, function(self)
        Choose(self, L.AH_SORT_TITLE, F.SORTS, function() return settings.ahSort[panelTab] or "default" end,
            L.AH_SORTS, function(k) F:SetSort(k) end)
    end)
    panel.sortBtn:SetPoint("LEFT", panel.arrange, "LEFT", 0, 0)
    panel.groupBtn = Pick("MilkshaksonTraderAHGroup", 170, function(self)
        Choose(self, L.AH_GROUP_TITLE, F.GROUPS, function() return settings.ahGroup or "none" end,
            L.AH_GROUPS, function(k) F:SetGroup(k) end)
    end)
    panel.groupBtn:SetPoint("LEFT", panel.sortBtn, "RIGHT", 6, 0)
    -- search inside the open tab (by item name or ID; each tab keeps its own text)
    local fb = CreateFrame("EditBox", "MilkshaksonTraderAHFilter", panel.arrange, "SearchBoxTemplate")
    fb:SetSize(PW - 24 - 346 - 16, 20)
    fb:SetPoint("LEFT", panel.groupBtn, "RIGHT", 12, 0)
    fb:SetAutoFocus(false)
    if type(fb.Instructions) == "table" then fb.Instructions:SetText(L.AH_FILTER) end
    -- (Render puts the tab's own text back on a tab switch: equal, so nothing happens;
    -- the template's clear button changes it without user input and still clears)
    fb:HookScript("OnTextChanged", function(self)
        local t = self:GetText() or ""
        if t ~= (tabFilter[panelTab] or "") then F:SetFilter(panelTab, t) end
    end)
    fb:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus(); F:SetFilter(panelTab, "") end)
    fb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    fb:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.AH_FILTER)
        GameTooltip:AddLine(L.AH_FILTER_TIP, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    fb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    panel.filter = fb
    -- busy: a goblin walks back and forth in the list box
    panel.stop = CreateFrame("Button", "MilkshaksonTraderAHStop", panel, "UIPanelButtonTemplate")
    panel.stop:SetSize(PW - 20, 22)
    panel.stop:SetPoint("TOPLEFT", 10, -30)
    panel.stop:SetText(L.AH_STOP)
    panel.stop:SetScript("OnClick", function() F:Stop() end)
    panel.stop:Hide()
    panel.goblin = F:Goblin(box)
    local RW = PW - 16 - 8 - 12   -- (room for the scroll bar)
    panel.bar = PageBar(box, function(v) offset = v; F:Render() end)
    panel.bar:SetPoint("TOPRIGHT", box, "TOPRIGHT", -4, -5)
    panel.bar:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -4, 5)
    for i = 1, ROWS do
        local row = CreateFrame("Frame", nil, box)
        row:SetSize(RW, ROW_H)
        row:SetPoint("TOPLEFT", box, "TOPLEFT", 4, -4 - (i - 1) * ROW_H)
        row:EnableMouse(true)
        row.stripe = row:CreateTexture(nil, "BACKGROUND")
        row.stripe:SetAllPoints()
        row.stripe:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.035 or 0)
        row.hl = row:CreateTexture(nil, "BORDER")
        row.hl:SetAllPoints()
        row.hl:SetColorTexture(1, 0.82, 0, 0.07)
        if ns.Theme then ns.Theme:Skin(row.hl, "accent", 0.12) end
        row.hl:Hide()
        row.sep = row:CreateTexture(nil, "BORDER")
        row.sep:SetHeight(1)
        row.sep:SetPoint("BOTTOMLEFT", 4, 0)
        row.sep:SetPoint("BOTTOMRIGHT", -4, 0)
        row.sep:SetColorTexture(1, 1, 1, 0.06)
        row:SetScript("OnEnter", function(self) self.hl:Show(); F:RowTooltip(self, rowEntry[i]) end)
        row:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
        row.iconBorder = row:CreateTexture(nil, "ARTWORK", nil, 1)
        row.iconBorder:SetSize(32, 32)
        row.iconBorder:SetPoint("LEFT", 5, 0)
        row.icon = row:CreateTexture(nil, "ARTWORK", nil, 2)
        row.icon:SetSize(30, 30)
        row.icon:SetPoint("CENTER", row.iconBorder, "CENTER")
        row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.name:SetPoint("TOPLEFT", row.iconBorder, "TOPRIGHT", 7, -1)
        row.name:SetPoint("RIGHT", -136, 0)
        row.name:SetJustifyH("LEFT")
        if row.name.SetWordWrap then row.name:SetWordWrap(false) end
        row.line = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.line:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
        row.line:SetPoint("RIGHT", -136, 0)
        row.line:SetJustifyH("LEFT")
        row.line:SetTextColor(0.85, 0.85, 0.85)
        if row.line.SetMaxLines then row.line:SetMaxLines(2) end
        row.btn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.btn.themeAct = true   -- Theme: edge so it reads as a button on the row's color
        row.btn:SetSize(70, 22)
        row.btn:SetPoint("RIGHT", -6, 0)
        row.btn:SetScript("OnClick", function()
            local e = rowEntry[i]
            if not e then return end
            if e.kind == "hold" then F:Post(e.itemID)
            elseif e.kind == "ignored" then F:Ask("unignore", e.itemID)
            elseif e.kind == "market" and not e.r then F:Search(e.itemID); F:Render()
            elseif e.kind == "vendor" then ns.Vendor:Buy(e)
            else F:Buy(e.r) end
        end)
        -- "+ List" for scan suggestions not in the search list; "In list" when it is.
        row.add = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.add:SetSize(56, 22)
        row.add:SetPoint("RIGHT", row.btn, "LEFT", -4, 0)
        row.add:SetText(L.AH_ADD_LIST)
        row.add:SetScript("OnClick", function()
            local e = rowEntry[i]
            if e then F:Ask("add", e.itemID) end
        end)
        -- "x": small red cross (ignore / remove, see XAction)
        row.ign = CreateFrame("Button", nil, row)
        row.ign:SetSize(20, 20)
        row.ign:SetPoint("RIGHT", row.add, "LEFT", -4, 0)
        row.ign:SetNormalTexture("Interface\\Buttons\\UI-StopButton")
        row.ign:SetHighlightTexture("Interface\\Buttons\\UI-StopButton", "ADD")
        row.ign:GetNormalTexture():SetVertexColor(0.9, 0.3, 0.3)
        row.ign:SetScript("OnClick", function(self)
            local e = rowEntry[i]
            if e then GameTooltip:Hide(); F:XClick(self, e) end
        end)
        row.ign:SetScript("OnEnter", function(self)
            local tip = ({ ignore = L.AH_IGNORE_TIP, unwatch = L.AH_UNWATCH_TIP, hold = L.AH_HOLD_TIP, vhold = L.VD_HOLD_TIP })[self:GetParent().xAction or ""]
            if not tip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        row.ign:SetScript("OnLeave", function() GameTooltip:Hide() end)
        -- group header (Group by: type): gold name + count over a thin bar
        row.head = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.head:SetPoint("LEFT", 8, 0)
        row.head:Hide()
        row.headBar = row:CreateTexture(nil, "ARTWORK")
        row.headBar:SetHeight(1)
        row.headBar:SetPoint("BOTTOMLEFT", 6, 2)
        row.headBar:SetPoint("BOTTOMRIGHT", -6, 2)
        row.headBar:SetColorTexture(1, 0.82, 0, 0.35)
        if ns.Theme then ns.Theme:Skin(row.headBar, "accent", 0.35) end
        row.headBar:Hide()
        row.inList = row:CreateFontString(nil, "OVERLAY", "GameFontGreenSmall")
        row.inList:SetPoint("CENTER", row.add, "CENTER", 0, 0)
        row.inList:SetText(L.AH_IN_LIST)
        -- bought items: a line of buttons under the name and description
        row.acts = F:ActionLine(row, i)
        rows[i] = row
    end
    if ns.Theme then ns.Theme:Skin(panel, "tree") end
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, d) offset = offset - d; F:Render() end)
    panel:SetScript("OnShow", function() F:Render() end)
    F:BuildRisk(title)
    -- the Trader window's tabs under it and its header band (Hub.lua)
    if ns.Hub then ns.Hub:Section(panel, "ah", title) end
end

-- "Beta, at your own risk" (user 2026-12-11): a card over the panel until the
-- player clicks "I understand" (settings.riskOK), and a "beta" tag next to the
-- title that shows it again.
function F:BuildRisk(title)
    local tag = CreateFrame("Button", "MilkshaksonTraderAHBeta", panel)
    tag:SetSize(40, 16)
    tag:SetPoint("LEFT", title, "RIGHT", 8, 0)
    tag.text = tag:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tag.text:SetPoint("CENTER")
    tag.text:SetText("|cffff9933" .. L.AH_BETA .. "|r")
    tag:SetScript("OnClick", function() F:ShowRisk(true) end)
    tag:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.AH_RISK_TITLE, 1, 0.6, 0.2)
        GameTooltip:AddLine(L.AH_RISK, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    tag:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local card = CreateFrame("Frame", "MilkshaksonTraderAHRisk", panel)
    card:SetPoint("TOPLEFT", 4, -28)
    card:SetPoint("BOTTOMRIGHT", -4, 4)
    card:SetFrameLevel(panel:GetFrameLevel() + 50)
    card:EnableMouse(true)   -- the panel's buttons wait until the player has read it
    local bg = card:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.02, 0.02, 0.03, 0.96)
    local icon = card:CreateTexture(nil, "ARTWORK")
    icon:SetSize(48, 48)
    icon:SetPoint("TOP", 0, -60)
    icon:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
    local head = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    head:SetPoint("TOP", icon, "BOTTOM", 0, -14)
    head:SetText(L.AH_RISK_TITLE)
    head:SetTextColor(1, 0.6, 0.2)
    local body = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    body:SetPoint("TOP", head, "BOTTOM", 0, -16)
    body:SetWidth(PW - 80)
    body:SetJustifyH("LEFT")
    body:SetText(L.AH_RISK)
    local ok = CreateFrame("Button", "MilkshaksonTraderAHRiskOK", card, "UIPanelButtonTemplate")
    ok:SetSize(180, 26)
    ok:SetPoint("TOP", body, "BOTTOM", 0, -24)
    ok:SetText(L.AH_RISK_OK)
    ok:SetScript("OnClick", function() settings.riskOK = true; card:Hide() end)
    panel.risk, panel.beta = card, tag
    F:ShowRisk(not settings.riskOK)
end

function F:ShowRisk(on)
    if panel and panel.risk then panel.risk:SetShown(on and true or false) end
end

function F:Panel() return panel end
function F.RowEntryAt(i) return rowEntry[i] end

function F:Toggle(show)
    if not panel then BuildPanel() end
    if show == nil then show = not panel:IsShown() end
    if show then Anchor() end
    if SettingsPanel and SettingsPanel:IsShown() then panel:SetFrameStrata("DIALOG") end
    if show then panel:Raise() end
    panel:SetShown(show)
    F:Render()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
function F:OnEvent(event, ...)
    if not settings then return end
    if ns.Vendor and ns.Vendor:OnEvent(event, ...) then return end
    if event == "AUCTION_HOUSE_SHOW" then
        -- something bought is in the bags: open on the Post tab
        if F:ToPost() > 0 then panelTab = "post"; offset = 0 end
        if settings.ahPanel then
            if ns.Hub then ns.Hub:Open("ah") else F:Toggle(true) end   -- the Auctions tab of the Trader window
        end
        -- other addons dock their frames on this same event: place the panel again after them
        C_Timer.After(0.3, function() if panel and panel:IsShown() then Anchor() end end)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        if panel then panel:Hide() end
        if watchFrame and watchFrame:IsShown() and watchFrame:GetPoint() and select(2, watchFrame:GetPoint()) == panel then
            watchFrame:Hide()
        end
        if confirm and confirm:IsShown() then confirm:Hide() end
        scanning, searching, quote, posting, quick = nil, nil, nil, nil, nil
        wipe(searchQueue)
    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        if scanning and scanning.phase == "wait" then
            scanning = { phase = "read", i = 0, n = Call("C_AuctionHouse.GetNumReplicateItems") or 0,
                items = {}, me = Call("UnitName", "player") }
            ScanStep()
        end
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        local itemID = ...
        if itemID then
            ReadSearch(itemID)
            if F.sellRefresh == itemID then
                F.sellRefresh = nil
                F:Post(itemID, true)
            end
            if F.refreshing == itemID then
                F.refreshing = nil
                local r = Evaluate(itemID)
                if r then
                    Say(L.AH_REFRESHED:format(ItemName(itemID), r.qty, Money(r.maxPrice), Money(r.resale), Money(r.profit)))
                else
                    local l = ladders[itemID]
                    Say(L.AH_GONE:format(ItemName(itemID), (l and l[1]) and Money(l[1].price) or "-"))
                end
            end
            if searching == itemID then C_Timer.After(0.5, NextSearch) end
            F:Render()
        end
    elseif event == "COMMODITY_PRICE_UPDATED" then
        if quote then AskBuy(...) end
    elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
        if quote then Say(L.AH_UNAVAILABLE) end
        quote = nil
        if confirm and confirm:IsShown() and confirm.pick then confirm:Hide() end
        F:Render()
    elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
        Bought()
    elseif event == "COMMODITY_PURCHASE_FAILED" then
        if quote then Say(L.AH_BUY_FAILED) end
        quote = nil
        F:Render()
    elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
        Posted()
    elseif event == "AUCTION_HOUSE_POST_WARNING" then
        -- the game wants a second confirmation (price far from the market)
        local p = posting
        if p then
            local d = settings.ahLastPost
            if d then d.events[#d.events + 1] = event end
            posting = nil
            -- Blizzard's AH shows its own warning too, but its button only confirms its own Sell tab
            if StaticPopup_Hide then pcall(StaticPopup_Hide, "AUCTION_HOUSE_POST_WARNING") end
            F:Confirm(L.AH_POST_WARN, nil, function() F:DoPost(p.itemID, p.qty, p.unit, true) end)
        end
    elseif event == "AUCTION_HOUSE_POST_ERROR" or event == "UI_ERROR_MESSAGE" then
        if posting then
            local _, msg = ...
            local d = settings.ahLastPost
            if d then d.events[#d.events + 1] = event .. " " .. tostring(msg or ...) end
            if event == "AUCTION_HOUSE_POST_ERROR" or msg then
                Say(L.AH_POST_FAILED:format(tostring(msg or event)))
                posting = nil
            end
        end
    elseif event == "MAIL_INBOX_UPDATE" then
        ReadMail()
        F:TrackMail()
    elseif event == "CHAT_MSG_SYSTEM" then
        F:TrackSold((...))
    elseif event == "AUCTION_HOUSE_SHOW_NOTIFICATION" or event == "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" then
        F:TrackNote(event, ...)
    elseif event == "BAG_UPDATE_DELAYED" then
        F:Render()
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
        or event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
        if quick and quick.phase == "browse" then
            if event ~= "ITEM_KEY_ITEM_INFO_RECEIVED" then QuickRead() end
        elseif browse.text and watchFrame and watchFrame:IsShown() then
            ReadBrowse()
        end
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        if searching then C_Timer.After(0.3, NextSearch) end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if watchFrame and watchFrame:IsShown() then F:RenderWatch() end
        if panel and panel:IsShown() then F:Render() end
    elseif event == "PLAYER_MONEY" then
        if panel and panel:IsShown() then F:Reevaluate() end
    end
end
