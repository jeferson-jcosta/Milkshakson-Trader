-- Data layer. Everything the addon knows lives in MilkshaksonTraderDB
-- (WTF\Account\<account>\SavedVariables\Milkshakson-Trader.lua).
--
-- Built for a future companion app that syncs to a remote database (see SYNC.md):
--   * every record has a stable id: "<install>-<n>" (install = random id of this
--     SavedVariables file, n = counter), never reused;
--   * every insert/update/delete bumps db.seq and stamps the record with it,
--     so an app can send "everything with seq > what the server confirmed";
--   * deletes leave a tombstone (deleted = true) while sync is on, so the
--     server learns about them; without sync the record is simply removed.
local _, ns = ...
local S = {}
ns.Store = S

S.SCHEMA = 1

local defaults = {
    chat = true,          -- print a summary after each trade
    tooltip = true,       -- trade history on item tooltips
    maxRecords = 5000,    -- local history size (oldest go first)
    locale = nil, point = nil, shown = false,
}

local db
local listeners = {}
local itemIndex       -- built on demand, dropped on every change

local function Hex(n)
    local t = {}
    for i = 1, n do t[i] = ("%x"):format(math.random(0, 15)) end
    return table.concat(t)
end

function S:Init()
    MilkshaksonTraderDB = MilkshaksonTraderDB or {}
    db = MilkshaksonTraderDB
    db.schema = db.schema or S.SCHEMA
    db.install = db.install or (("%x"):format(time()) .. Hex(4))
    db.seq = db.seq or 0
    db.n = db.n or 0
    db.records = db.records or {}
    db.sync = db.sync or {}
    if db.sync.enabled == nil then db.sync.enabled = false end   -- set by the companion app
    db.sync.ackSeq = db.sync.ackSeq or 0                            -- highest seq the server confirmed
    db.settings = db.settings or {}
    for k, v in pairs(defaults) do
        if db.settings[k] == nil then db.settings[k] = v end
    end
    return db
end

function S:DB() return db end
function S:Settings() return db.settings end

function S:OnChange(fn) listeners[#listeners + 1] = fn end

local function Changed(rec)
    itemIndex = nil
    for _, fn in ipairs(listeners) do
        local ok, err = pcall(fn, rec)
        if not ok then geterrorhandler()(err) end
    end
end

local function Touch(rec)
    db.seq = db.seq + 1
    rec.seq = db.seq
    rec.updated = time()
    rec.v = (rec.v or 0) + 1
end

-- Oldest records go when the history is over the limit. With sync on, only
-- records the server already confirmed are dropped (they are kept there).
function S:Prune()
    local max = tonumber(db.settings.maxRecords) or 5000
    local list = {}
    for _, r in pairs(db.records) do
        if not r.deleted then list[#list + 1] = r end
    end
    if #list <= max then return 0 end
    table.sort(list, function(a, b) return (a.created or 0) < (b.created or 0) end)
    local removed = 0
    for i = 1, #list - max do
        local r = list[i]
        if not db.sync.enabled or (r.seq or 0) <= db.sync.ackSeq then
            db.records[r.id] = nil
            removed = removed + 1
        end
    end
    -- confirmed tombstones are no longer needed either
    for id, r in pairs(db.records) do
        if r.deleted and (r.seq or 0) <= db.sync.ackSeq then db.records[id] = nil end
    end
    return removed
end

function S:Add(rec)
    db.n = db.n + 1
    rec.id = db.install .. "-" .. db.n
    rec.created = rec.created or time()
    Touch(rec)
    db.records[rec.id] = rec
    S:Prune()
    Changed(rec)
    return rec
end

function S:Get(id) return db.records[id] end

function S:SetNote(id, note)
    local r = db.records[id]
    if not r or r.deleted then return end
    note = note and strtrim(note) or ""
    r.note = note ~= "" and note or nil
    Touch(r)
    Changed(r)
end

function S:Delete(id)
    local r = db.records[id]
    if not r then return end
    if db.sync.enabled then
        db.records[id] = { id = id, type = r.type, created = r.created, v = r.v, deleted = true }
        Touch(db.records[id])
    else
        db.records[id] = nil
    end
    Changed(r)
end

-- Removes the local history. The install id and counters stay, so ids are
-- never reused (a synced server keeps its copy).
function S:Clear()
    wipe(db.records)
    Changed(nil)
end

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------
local function ItemsText(list)
    local t = {}
    for _, it in ipairs(list or {}) do t[#t + 1] = (it.name or "?") .. " " .. (it.link or "") end
    return table.concat(t, " ")
end

-- Newest first. filter = free text: every word must appear in the player
-- name, character, zone, note or item names.
function S:List(filter)
    local words = {}
    for w in (filter or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    local out = {}
    for _, r in pairs(db.records) do
        if not r.deleted then
            local ok = true
            if #words > 0 then
                local hay = table.concat({ r.with or "", r.char or "", r.zone or "", r.note or "",
                    ItemsText(r.gave), ItemsText(r.got) }, " "):lower()
                for _, w in ipairs(words) do
                    if not hay:find(w, 1, true) then ok = false; break end
                end
            end
            if ok then out[#out + 1] = r end
        end
    end
    table.sort(out, function(a, b)
        if (a.created or 0) ~= (b.created or 0) then return (a.created or 0) > (b.created or 0) end
        return (a.seq or 0) > (b.seq or 0)
    end)
    return out
end

function S:Totals(list)
    local t = { n = #list, gotMoney = 0, gaveMoney = 0 }
    for _, r in ipairs(list) do
        t.gotMoney = t.gotMoney + (r.gotMoney or 0)
        t.gaveMoney = t.gaveMoney + (r.gaveMoney or 0)
    end
    t.net = t.gotMoney - t.gaveMoney
    return t
end

-- Per item: how many times / units given and received, and the last trade.
function S:ItemStats(itemID)
    if not itemID then return nil end
    if not itemIndex then
        itemIndex = {}
        for _, r in pairs(db.records) do
            if not r.deleted then
                for side, list in pairs({ gave = r.gave, got = r.got }) do
                    for _, it in ipairs(list or {}) do
                        if it.item then
                            local s = itemIndex[it.item] or { gave = 0, got = 0, gaveN = 0, gotN = 0 }
                            itemIndex[it.item] = s
                            s[side] = s[side] + 1
                            s[side .. "N"] = s[side .. "N"] + (it.n or 1)
                            if not s.last or (r.created or 0) > (s.last.created or 0) then
                                s.last, s.lastSide = r, side
                            end
                        end
                    end
                end
            end
        end
    end
    return itemIndex[itemID]
end

---------------------------------------------------------------------------
-- Export (CSV, one trade per line). Money in copper.
---------------------------------------------------------------------------
local function Csv(v)
    v = tostring(v == nil and "" or v)
    if v:find('[",\n;]') then v = '"' .. v:gsub('"', '""') .. '"' end
    return v
end

local function ItemsPlain(list)
    local t = {}
    for _, it in ipairs(list or {}) do t[#t + 1] = (it.n or 1) .. "x " .. (it.name or ("item:" .. tostring(it.item))) end
    return table.concat(t, "; ")
end

function S:ExportCSV(list)
    local lines = { "id,date,character,with,gave_items,gave_copper,got_items,got_copper,net_copper,service,zone,note" }
    for _, r in ipairs(list or S:List()) do
        local svc = r.service and (r.service.enchant or r.service.mine or r.service.theirs) or ""
        lines[#lines + 1] = table.concat({
            Csv(r.id), Csv(date("%Y-%m-%d %H:%M:%S", r.created or 0)), Csv(r.char), Csv(r.with),
            Csv(ItemsPlain(r.gave)), Csv(r.gaveMoney or 0), Csv(ItemsPlain(r.got)), Csv(r.gotMoney or 0),
            Csv((r.gotMoney or 0) - (r.gaveMoney or 0)), Csv(svc), Csv(r.zone), Csv(r.note),
        }, ",")
    end
    return table.concat(lines, "\n")
end
