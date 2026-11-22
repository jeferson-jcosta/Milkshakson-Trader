-- Trade capture. The game forgets what was in the trade window once it
-- closes, so a snapshot is taken on every change and saved only when the
-- game says the trade completed (ERR_TRADE_COMPLETE).
local _, ns = ...
local C = {}
ns.Capture = C

local SLOTS = 6        -- MAX_TRADABLE_ITEMS
local SERVICE = 7      -- "Will not be traded" slot (enchant / lockpick service)
local PENDING_TTL = 5  -- seconds to wait for "Trade complete" after the window closed

local session          -- open trade window
local pending          -- closed, waiting for the result message

C.EVENTS = {
    "TRADE_SHOW", "TRADE_CLOSED", "TRADE_REQUEST_CANCEL",
    "TRADE_PLAYER_ITEM_CHANGED", "TRADE_TARGET_ITEM_CHANGED",
    "TRADE_MONEY_CHANGED", "TRADE_ACCEPT_UPDATE",
    "UI_INFO_MESSAGE", "UI_ERROR_MESSAGE",
}

local function Call(name, ...)
    local fn = _G[name]
    if type(fn) == "function" then return fn(...) end
end

local function ItemID(link) return link and tonumber(link:match("item:(%d+)")) end

local function ReadSide(infoFn, linkFn)
    local list = {}
    for i = 1, SLOTS do
        local name, _, qty = Call(infoFn, i)
        local link = Call(linkFn, i)
        if name or link then
            list[#list + 1] = {
                item = ItemID(link), link = link,
                name = name or (link and link:match("%[(.-)%]")),
                n = (qty and qty > 0) and qty or 1,
            }
        end
    end
    return list
end

local function Snapshot()
    local s = session
    if not s then return end
    s.gave = ReadSide("GetTradePlayerItemInfo", "GetTradePlayerItemLink")
    s.got = ReadSide("GetTradeTargetItemInfo", "GetTradeTargetItemLink")
    s.gaveMoney = Call("GetPlayerTradeMoney") or 0
    s.gotMoney = Call("GetTargetTradeMoney") or 0
    -- Slot 7: my item enchanted by them (player side) or theirs by me (target side).
    local pName, _, _, _, pEnch = Call("GetTradePlayerItemInfo", SERVICE)
    local tName, _, _, _, _, tEnch = Call("GetTradeTargetItemInfo", SERVICE)
    if pName or tName then
        s.service = {
            mine = Call("GetTradePlayerItemLink", SERVICE) or pName,
            theirs = Call("GetTradeTargetItemLink", SERVICE) or tName,
            enchant = (pEnch ~= "" and pEnch) or (tEnch ~= "" and tEnch) or nil,
        }
    else
        s.service = nil
    end
end

local function Empty(s)
    return #(s.gave or {}) == 0 and #(s.got or {}) == 0
        and (s.gaveMoney or 0) == 0 and (s.gotMoney or 0) == 0 and not s.service
end

local function Commit(s)
    if not s or s.done then return end
    s.done = true
    session, pending = nil, nil
    if Empty(s) then return end
    local rec = ns.Store:Add({
        type = "trade", char = s.char, realm = s.realm, faction = s.faction,
        with = s.with, withRealm = s.withRealm, withGuid = s.withGuid,
        zone = s.zone, mapID = s.mapID, created = s.started,
        gave = s.gave, gaveMoney = s.gaveMoney, got = s.got, gotMoney = s.gotMoney,
        service = s.service,
    })
    if ns.OnTrade then ns.OnTrade(rec) end
end

local function Start()
    local name, realm = Call("UnitName", "NPC")
    local myRealm = Call("GetRealmName")
    session = {
        started = time(),
        char = Call("UnitName", "player"), realm = myRealm,
        faction = Call("UnitFactionGroup", "player"),
        with = name, withRealm = (realm and realm ~= "") and realm or myRealm,
        withGuid = Call("UnitGUID", "NPC"),
        zone = Call("GetRealZoneText"),
        mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil,
    }
    pending = nil
    Snapshot()
end

function C:OnEvent(event, ...)
    if event == "TRADE_SHOW" then
        Start()
    elseif event == "TRADE_PLAYER_ITEM_CHANGED" or event == "TRADE_TARGET_ITEM_CHANGED"
        or event == "TRADE_MONEY_CHANGED" or event == "TRADE_ACCEPT_UPDATE" then
        if not session then Start() else Snapshot() end
    elseif event == "TRADE_CLOSED" then
        if session then
            pending, session = session, nil
            pending.closedAt = GetTime()
        end
    elseif event == "TRADE_REQUEST_CANCEL" then
        session, pending = nil, nil
    elseif event == "UI_INFO_MESSAGE" or event == "UI_ERROR_MESSAGE" then
        local _, msg = ...
        if event == "UI_INFO_MESSAGE" and msg and msg == ERR_TRADE_COMPLETE then
            local s = session or pending
            if s and (s == session or GetTime() - (s.closedAt or 0) <= PENDING_TTL) then Commit(s) end
        elseif msg and (msg == ERR_TRADE_CANCELLED or msg == ERR_TRADE_BAG_FULL or msg == ERR_TRADE_TARGET_BAG_FULL
            or msg == ERR_TRADE_MAX_COUNT_EXCEEDED or msg == ERR_TRADE_TARGET_MAX_COUNT_EXCEEDED) then
            session, pending = nil, nil
        end
    end
end

---------------------------------------------------------------------------
-- /tr probe: what of the trade API this client has.
---------------------------------------------------------------------------
C.PROBE_FUNCS = {
    "GetTradePlayerItemInfo", "GetTradePlayerItemLink", "GetTradeTargetItemInfo", "GetTradeTargetItemLink",
    "GetPlayerTradeMoney", "GetTargetTradeMoney", "UnitName", "UnitGUID", "GetRealZoneText", "GetRealmName",
    "C_Map.GetBestMapForUnit", "TooltipDataProcessor.AddTooltipPostCall", "MenuUtil.CreateContextMenu",
    "GetInboxHeaderInfo", "GetInboxItemLink", "GetInboxInvoiceInfo", "GetMerchantNumItems",
}
C.PROBE_EVENTS = {
    "TRADE_SHOW", "TRADE_CLOSED", "TRADE_REQUEST_CANCEL", "TRADE_PLAYER_ITEM_CHANGED", "TRADE_TARGET_ITEM_CHANGED",
    "TRADE_MONEY_CHANGED", "TRADE_ACCEPT_UPDATE", "UI_INFO_MESSAGE", "UI_ERROR_MESSAGE",
    "MAIL_INBOX_UPDATE", "MERCHANT_SHOW", "PLAYER_MONEY",
}
C.PROBE_STRINGS = { "ERR_TRADE_COMPLETE", "ERR_TRADE_CANCELLED", "ERR_TRADE_BAG_FULL" }

local function Lookup(path)
    local v = _G
    for part in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        v = v[part]
    end
    return v
end

function C:Probe()
    local ok, missing = {}, {}
    for _, f in ipairs(C.PROBE_FUNCS) do
        if type(Lookup(f)) == "function" then ok[#ok + 1] = f else missing[#missing + 1] = f end
    end
    local probe = CreateFrame("Frame")
    for _, e in ipairs(C.PROBE_EVENTS) do
        local valid
        if C_EventUtils and C_EventUtils.IsEventValid then
            valid = C_EventUtils.IsEventValid(e)
        else
            valid = pcall(probe.RegisterEvent, probe, e)
        end
        if valid then ok[#ok + 1] = e else missing[#missing + 1] = e end
    end
    probe:UnregisterAllEvents()
    for _, s in ipairs(C.PROBE_STRINGS) do
        if type(_G[s]) == "string" then ok[#ok + 1] = s .. '="' .. _G[s] .. '"' else missing[#missing + 1] = s end
    end
    return ok, missing
end
