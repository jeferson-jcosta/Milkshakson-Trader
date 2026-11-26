-- Market: which commodities trade steadily on your realm, from Auctionator's
-- price history (optional: without Auctionator the "Traded" tab says so).
-- Auctionator keeps, per item and day, the lowest / highest minimum price and
-- the highest quantity listed (no sales). Read from its internal database
-- (Auctionator.Database.db), always inside pcall: an Auctionator update that
-- changes it only turns this tab off.
local _, ns = ...
local M = {}
ns.Market = M

local WINDOW = 14     -- days looked at
local MIN_DAYS = 4    -- seen on at least this many of them
local TOP = 100       -- items kept in the ranking
local BARGAIN = 0.20  -- last price this far under the mean = bargain
M.WINDOW, M.MIN_DAYS, M.BARGAIN = WINDOW, MIN_DAYS, BARGAIN

local cache, cacheAt

local function DB()
    local A = rawget(_G, "Auctionator")
    local D = type(A) == "table" and rawget(A, "Database")
    local db = type(D) == "table" and rawget(D, "db")
    if type(db) ~= "table" then return nil end
    return db, A
end

-- Auctionator loaded and its database readable.
function M:Ready() return DB() ~= nil end

local function Today(A)
    local C = type(A) == "table" and rawget(A, "Constants")
    local d0 = type(C) == "table" and C.SCAN_DAY_0
    if type(d0) ~= "number" then return nil end
    return math.floor((time() - d0) / 86400)
end

-- days seen, average quantity listed, mean / spread of the daily low price,
-- last seen minimum and how many days ago.
local function Stats(e, today)
    if type(e) ~= "table" or type(e.h) ~= "table" then return nil end
    local n, qs, ps, last = 0, 0, {}, nil
    for day, hi in pairs(e.h) do
        local d = tonumber(day)
        if d and type(hi) == "number" and today - d >= 0 and today - d < WINDOW then
            n = n + 1
            ps[#ps + 1] = (type(e.l) == "table" and tonumber(e.l[day])) or hi
            qs = qs + ((type(e.a) == "table" and tonumber(e.a[day])) or 0)
            if not last or d > last then last = d end
        end
    end
    if n == 0 then return nil end
    local sum = 0
    for _, p in ipairs(ps) do sum = sum + p end
    local mean = sum / n
    local var = 0
    for _, p in ipairs(ps) do var = var + (p - mean) ^ 2 end
    local cv = mean > 0 and math.sqrt(var / n) / mean or 1
    local cur = tonumber(e.m)
    local s = { days = n, qty = qs / n, mean = math.floor(mean + 0.5), cv = cv, cur = cur, age = today - last }
    s.drop = (cur and cur > 0 and s.age <= 1 and mean > 0) and (1 - cur / mean) or 0
    s.bargain = s.drop >= BARGAIN
    return s
end
M.Stats = Stats

function M:Info(itemID)
    local db, A = DB()
    if not db then return nil end
    local today = Today(A)
    if not today then return nil end
    local ok, s = pcall(Stats, db[tostring(itemID)], today)
    return ok and s or nil
end

-- Usual price from Auctionator (mean of the daily lows), nil when unknown.
function M:Mean(itemID)
    local s = M:Info(itemID)
    return s and s.days >= 2 and s.mean or nil
end

-- Steadiest traded items: seen most days, more listed, stable price.
function M:Rank(force)
    if cache and not force and GetTime() - (cacheAt or 0) < 300 then return cache end
    local db, A = DB()
    if not db then cache = nil; return nil end
    local today = Today(A)
    if not today then return nil end
    local out = {}
    local ok = pcall(function()
        for key, e in pairs(db) do
            if type(key) == "string" and key:match("^%d+$") then -- plain items (not gear "gr:" / pets "p:")
                local s = Stats(e, today)
                if s and s.days >= MIN_DAYS and s.qty >= 2 and s.mean > 0 then
                    s.id = tonumber(key)
                    s.score = (s.days / WINDOW) * (math.log(1 + s.qty) / math.log(10)) * (1 - math.min(s.cv, 0.9))
                    out[#out + 1] = s
                end
            end
        end
    end)
    if not ok then cache = nil; return nil end
    table.sort(out, function(a, b) return a.score > b.score end)
    for i = #out, TOP + 1, -1 do out[i] = nil end
    cache, cacheAt = out, GetTime()
    return out
end

function M:Invalidate() cache = nil end
