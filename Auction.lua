-- Auction House, step 1: probe. Finds out what of the auction API this
-- client has and, with the Auction House open, runs one real search for an
-- item (Linen Cloth by default) and a deposit calculation. Everything goes to
-- MilkshaksonTraderDB.lastProbe so it can be read from the SavedVariables file.
-- Buy/sell suggestions are built only on what this probe shows the game gives.
local _, ns = ...
local A = {}
ns.Auction = A

local DEFAULT_ITEM = 2589   -- Linen Cloth
local WAIT = 6              -- seconds to wait for search results
local MAX_ROWS = 20

A.FUNCS = {
    -- modern (retail-style) auction API
    "C_AuctionHouse.MakeItemKey", "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.SendBrowseQuery",
    "C_AuctionHouse.GetNumCommoditySearchResults", "C_AuctionHouse.GetCommoditySearchResultInfo",
    "C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse.GetItemSearchResultInfo",
    "C_AuctionHouse.GetItemCommodityStatus", "C_AuctionHouse.GetItemKeyInfo",
    "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo",
    "C_AuctionHouse.CalculateCommodityDeposit", "C_AuctionHouse.CalculateItemDeposit",
    "C_AuctionHouse.StartCommoditiesPurchase", "C_AuctionHouse.ConfirmCommoditiesPurchase",
    "C_AuctionHouse.PlaceBid", "C_AuctionHouse.PostCommodity", "C_AuctionHouse.PostItem",
    "C_AuctionHouse.GetOwnedAuctions", "C_AuctionHouse.QueryOwnedAuctions", "C_AuctionHouse.IsThrottledMessageSystemReady",
    "C_AuctionHouse.GetCancelCost", "C_AuctionHouse.CancelAuction",
    -- classic auction API
    "QueryAuctionItems", "GetNumAuctionItems", "GetAuctionItemInfo", "GetAuctionItemLink",
    "PlaceAuctionBid", "PostAuction", "StartAuction", "CalculateAuctionDeposit", "GetAuctionDeposit",
    "GetAuctionHouseDepositRate", "CanSendAuctionQuery",
    -- helpers
    "C_Item.GetItemInfo", "GetItemInfo", "C_Container.GetContainerItemInfo", "GetMoney",
}
A.EVENTS = {
    "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "REPLICATE_ITEM_LIST_UPDATE",
    "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
    "AUCTION_HOUSE_AUCTION_CREATED", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
    "AUCTION_ITEM_LIST_UPDATE", "AUCTION_OWNED_LIST_UPDATE",
}
A.FRAMES = { "AuctionHouseFrame", "AuctionFrame" }

local open = false
local job               -- running live probe

local function Lookup(path)
    local v = _G
    for part in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        v = v[part]
    end
    return v
end

local function Fn(path)
    local f = Lookup(path)
    if type(f) == "function" then return f end
end

local function Pass(ok, ...)
    if not ok then return false, tostring((...)) end
    return true, ...
end

local function Try(f, ...)
    if not f then return false, "missing" end
    return Pass(pcall(f, ...))
end

local function Plain(v, depth)
    depth = depth or 0
    local t = type(v)
    if t == "table" then
        if depth > 2 then return "{...}" end
        local o = {}
        for k, x in pairs(v) do
            if type(k) == "string" or type(k) == "number" then o[k] = Plain(x, depth + 1) end
        end
        return o
    elseif t == "function" or t == "userdata" or t == "thread" then
        return "<" .. t .. ">"
    end
    if issecretvalue and issecretvalue(v) then return "<secret>" end
    return v
end

function A:IsOpen() return open end

-- Static part: functions, events, frames, every key of C_AuctionHouse.
function A:Static()
    local p = { ok = {}, missing = {}, events = {}, eventsMissing = {}, frames = {} }
    for _, f in ipairs(A.FUNCS) do
        if Fn(f) then p.ok[#p.ok + 1] = f else p.missing[#p.missing + 1] = f end
    end
    local probe = CreateFrame("Frame")
    for _, e in ipairs(A.EVENTS) do
        local valid
        if C_EventUtils and C_EventUtils.IsEventValid then valid = C_EventUtils.IsEventValid(e)
        else valid = pcall(probe.RegisterEvent, probe, e) end
        if valid then p.events[#p.events + 1] = e else p.eventsMissing[#p.eventsMissing + 1] = e end
    end
    probe:UnregisterAllEvents()
    for _, n in ipairs(A.FRAMES) do p.frames[n] = _G[n] ~= nil end
    if type(C_AuctionHouse) == "table" then
        p.cApi = {}
        for k in pairs(C_AuctionHouse) do p.cApi[#p.cApi + 1] = tostring(k) end
        table.sort(p.cApi)
    end
    p.enums = {}
    for _, n in ipairs({ "AuctionHouseSortOrder", "AuctionHouseTimeLeftBand", "ItemCommodityStatus" }) do
        p.enums[n] = Enum and Plain(Enum[n]) or nil
    end
    p.cutGlobals = {}
    for _, n in ipairs({ "AUCTION_HOUSE_CUT_PERCENT", "AUCTION_CUT", "AUCTION_HOUSE_CUT" }) do
        if _G[n] ~= nil then p.cutGlobals[n] = Plain(_G[n]) end
    end
    return p
end

local function Count(f, ...)
    local ok, n = Try(f, ...)
    return (ok and type(n) == "number") and n or 0
end

local function ReadCommodity(itemID)
    local n = Count(Fn("C_AuctionHouse.GetNumCommoditySearchResults"), itemID)
    local rows = {}
    for i = 1, math.min(n, MAX_ROWS) do
        local ok, r = Try(Fn("C_AuctionHouse.GetCommoditySearchResultInfo"), itemID, i)
        rows[#rows + 1] = ok and Plain(r) or ("error: " .. tostring(r))
    end
    return n, rows
end

local function ReadItem(key)
    local n = Count(Fn("C_AuctionHouse.GetNumItemSearchResults"), key)
    local rows = {}
    for i = 1, math.min(n, MAX_ROWS) do
        local ok, r = Try(Fn("C_AuctionHouse.GetItemSearchResultInfo"), key, i)
        rows[#rows + 1] = ok and Plain(r) or ("error: " .. tostring(r))
    end
    return n, rows
end

local function ReadClassic()
    local n = Count(Fn("GetNumAuctionItems"), "list")
    local rows = {}
    for i = 1, math.min(n, MAX_ROWS) do
        rows[#rows + 1] = Plain({ select(2, Try(Fn("GetAuctionItemInfo"), "list", i)) })
    end
    return n, rows
end

local function Deposits(p, itemID)
    p.deposit = {}
    for _, d in ipairs({ 1, 2, 3 }) do
        local ok, v = Try(Fn("C_AuctionHouse.CalculateCommodityDeposit"), itemID, d, 10)
        p.deposit["commodity_d" .. d .. "_x10"] = ok and Plain(v) or v
    end
    local ok, v = Try(Fn("GetAuctionHouseDepositRate"))
    p.deposit.classicRate = ok and Plain(v) or v
end

local function Finish(reason)
    local j = job
    if not j then return end
    job = nil
    local p = j.p
    p.finished = reason
    if j.kind == "commodity" or j.kind == "item" then
        local nc, rc = ReadCommodity(j.itemID)
        p.commodityCount, p.commodityRows = nc, rc
        if j.key then
            local ni, ri = ReadItem(j.key)
            p.itemCount, p.itemRows = ni, ri
        end
    elseif j.kind == "classic" then
        p.classicCount, p.classicRows = ReadClassic()
    end
    if j.done then j.done(p) end
end

-- Live part: needs the Auction House window open.
function A:Live(itemID, done)
    itemID = itemID or DEFAULT_ITEM
    local p = { itemID = itemID, events = {}, started = time() }
    local okInfo, name, _, _, _, _, _, _, _, _, _, sellPrice = Try(Fn("C_Item.GetItemInfo") or Fn("GetItemInfo"), itemID)
    p.itemName, p.vendorSell = okInfo and name or nil, okInfo and sellPrice or nil
    local ok, status = Try(Fn("C_AuctionHouse.GetItemCommodityStatus"), itemID)
    p.commodityStatus = ok and Plain(status) or status
    Deposits(p, itemID)
    job = { p = p, itemID = itemID, done = done }

    local makeKey, search = Fn("C_AuctionHouse.MakeItemKey"), Fn("C_AuctionHouse.SendSearchQuery")
    if makeKey and search then
        local okK, key = Try(makeKey, itemID)
        job.key = okK and key or nil
        p.itemKey = okK and Plain(key) or key
        local sorts = {}
        if Enum and Enum.AuctionHouseSortOrder then
            sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
        end
        local okS, err = Try(search, job.key, sorts, false)
        p.search = okS and "sent" or err
        job.kind = "commodity"
    elseif Fn("QueryAuctionItems") then
        local okS, err = Try(Fn("QueryAuctionItems"), name or "", nil, nil, 0, false, -1, false, true)
        p.search = okS and "sent (classic)" or err
        job.kind = "classic"
    else
        p.search = "no search function"
        Finish("no api")
        return
    end
    local mine = job
    C_Timer.After(WAIT, function() if job == mine then Finish("timeout") end end)
end

function A:OnEvent(event, ...)
    if event == "AUCTION_HOUSE_SHOW" then open = true
    elseif event == "AUCTION_HOUSE_CLOSED" then open = false end
    if job then
        local e = job.p.events
        if #e < 30 then e[#e + 1] = { event = event, args = Plain({ ... }) } end
        if event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_UPDATED"
            or event == "AUCTION_ITEM_LIST_UPDATE" then
            local mine = job
            C_Timer.After(0.3, function() if job == mine then Finish(event) end end)
        end
    end
end

-- /tr probe ah [itemID|link]
function A:Probe(arg, report)
    local itemID = tonumber((arg or ""):match("item:(%d+)") or (arg or ""):match("^(%d+)$")) or DEFAULT_ITEM
    local db = ns.Store:DB()
    local p = { time = time(), static = A:Static(), ahOpen = open
        or (AuctionHouseFrame and AuctionHouseFrame.IsShown and AuctionHouseFrame:IsShown())
        or (AuctionFrame and AuctionFrame.IsShown and AuctionFrame:IsShown()) or false }
    db.lastProbe = p
    if not p.ahOpen then
        report(p, nil)
        return
    end
    A:Live(itemID, function(live)
        p.live = live
        report(p, live)
    end)
end
