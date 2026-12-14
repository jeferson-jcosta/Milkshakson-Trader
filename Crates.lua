-- Waylaid crates (Merchant's Favor): what each crate in your bags accepts,
-- what you already have for it, and what the missing part costs.
--
-- The game writes the accepted bundles in the crate's own tooltip (a "Use:"
-- line: "Fill the crate with any bundle of the following list:" then one
-- "- 8 Runecloth Bolts" per line). The names there are PLURAL and carry no
-- item ID, so a bundle is tied to an item by its name made singular with the
-- same rules on both sides (Canon), against names the game gives us: items
-- in your bags / bank, and Auction House browse results. Nothing hardcoded.
--   * mouse over a crate: per bundle "you have x/y" and the cost of what is missing;
--   * window "Waylaid crates" (/tr crates, Trader window, Options): every
--     bundle of the crates in your bags, the cheapest to complete first, with
--     "Search AH" (the game's own search; you buy there yourself) and, with the
--     Auction House open, "Update prices" (one browse per bundle).
-- /tr debug crates copies the raw tooltip lines (MilkshaksonTraderDB.crateDebug).
local _, ns = ...
local L = ns.L
local C = {}
ns.Crates = C

local W, H, TOP, ROW = 560, 480, 34, 22
-- list columns, from the right edge: Search button, cost of what is missing, unit price, missing, have
local COL_BTN, COL_COST, COL_UNIT, COL_MISS, COL_HAVE = 84, 100, 88, 44, 52

local function Call(f, ...)
    if type(f) ~= "function" then return nil end
    local function pack(...) return { n = select("#", ...), ... } end
    local r = pack(pcall(f, ...))
    if r[1] then return (unpack or table.unpack)(r, 2, r.n) end
end

-- the saved settings (nil until the addon has loaded them)
local function S()
    local St = ns.Store
    if not (St and St.DB and St:DB()) then return nil end
    return St:Settings()
end
local function Money(c) return (ns.Money and ns.Money(c)) or (GetCoinTextureString and GetCoinTextureString(c)) or tostring(c) end
local function issecret(v) local f = issecretvalue return f ~= nil and f(v) or false end

local function BagLast()
    return (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + ((NUM_REAGENTBAG_SLOTS or 0) > 0 and 1 or 0)
end
local REAGENT_BAG = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 5

---------------------------------------------------------------------------
-- Names: plural (crate) and singular (item) made the same
---------------------------------------------------------------------------
local PT = { { "ízes$", "iz" }, { "ões$", "ão" }, { "ães$", "ão" }, { "ãos$", "ão" }, { "éis$", "el" }, { "eis$", "el" }, { "ais$", "al" },
    { "óis$", "ol" }, { "uis$", "ul" }, { "zes$", "z" }, { "res$", "r" }, { "ns$", "m" }, { "s$", "" } }
local EN = { { "ies$", "y" }, { "ches$", "ch" }, { "shes$", "sh" }, { "xes$", "x" }, { "sses$", "ss" }, { "s$", "" } }

local function Word(w, rules)
    if #w <= 3 then return w end
    for _, r in ipairs(rules) do
        local out, n = w:gsub(r[1], r[2])
        if n > 0 then return out end
    end
    return w
end

-- "Raízes-da-vida" / "Raiz-da-vida" -> "raizdavida"... both sides the same rules
function C.Canon(name)
    if type(name) ~= "string" then return nil end
    local loc = GetLocale and GetLocale() or "enUS"
    local rules = (loc == "ptBR" or loc == "ptPT") and PT or EN
    local out = {}
    -- A-Z only: the C lower() may change the UTF-8 bytes of accents
    for w in name:gsub("[A-Z]", string.lower):gmatch("[^%s%-]+") do out[#out + 1] = Word(w, rules) end
    local s = table.concat(out, "")
    -- accents vary between the plural and the singular (Raízes / Raiz)
    s = s:gsub("[\195][\160-\165]", "a"):gsub("[\195][\168-\171]", "e"):gsub("[\195][\172-\175]", "i")
        :gsub("[\195][\178-\182]", "o"):gsub("[\195][\185-\188]", "u"):gsub("\195\167", "c")
    return s
end

-- the bundle's name in the singular, as the item is named ("Barras de Aço" ->
-- "Barra de Aço"), case and hyphens kept: what the Auction House search gets
function C.Singular(name)
    if type(name) ~= "string" then return name end
    local loc = GetLocale and GetLocale() or "enUS"
    local rules = (loc == "ptBR" or loc == "ptPT") and PT or EN
    return (name:gsub("[^%s%-]+", function(w) return Word(w, rules) end))
end

local function Clean(s)
    return (tostring(s or ""):gsub("|c[nN][^:]*:", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- the bundles of a crate from its tooltip lines: { { qty, name, canon }, ... } or nil
function C.Parse(lines)
    local out
    for _, raw in ipairs(lines or {}) do
        local text = type(raw) == "table" and raw.leftText or raw
        if type(text) == "string" and not issecret(text) and text:find("\n") then
            for line in Clean(text):gmatch("[^\n]+") do
                local qty, name = line:match("^%s*%-%s*(%d+)%s*[xX×]?%s+(.-)%s*$")
                if qty and name ~= "" then
                    out = out or {}
                    out[#out + 1] = { qty = tonumber(qty), name = name, canon = C.Canon(name) }
                end
            end
        end
        if out then return out end
    end
end

---------------------------------------------------------------------------
-- Known items: canon name -> itemID (bags, bank, AH), account-wide
---------------------------------------------------------------------------
local function Known()
    local s = S()
    if not s then return {} end
    s.crateNames = s.crateNames or {}
    return s.crateNames
end

local function Learn(id, name)
    if not (id and name) or issecret(name) then return end
    local k = C.Canon(name)
    if k and k ~= "" then Known()[k] = id end
end

local function ItemName(id)
    return Call(C_Item and C_Item.GetItemNameByID, id) or Call(GetItemInfo, id)
end

local function Slots(first, last, fn)
    local C2 = C_Container
    if not (C2 and C2.GetContainerNumSlots) then return end
    for bag = first, last do
        for slot = 1, tonumber(Call(C2.GetContainerNumSlots, bag)) or 0 do
            local info = Call(C2.GetContainerItemInfo, bag, slot)
            if type(info) == "table" and info.itemID then fn(bag, slot, info) end
        end
    end
end

local function LinkName(info)
    local l = type(info.hyperlink) == "string" and not issecret(info.hyperlink) and info.hyperlink:match("%[(.-)%]")
    return (l and l ~= "") and l or ItemName(info.itemID)
end

-- trade goods in the bags (and the bank while it is open) teach their names
function C:LearnBags(bank)
    local first, last = 0, BagLast()
    if bank then first, last = -3, 20 end
    Slots(first, last, function(_, _, info)
        local _, _, _, _, _, classID = Call(C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant, info.itemID)
        if classID == 7 or classID == 5 then Learn(info.itemID, LinkName(info)) end
    end)
end

-- how many you have: bags, bank, reagent bank, warband bank (what the game counts)
local function Have(id)
    local f = C_Item and C_Item.GetItemCount or GetItemCount
    return tonumber(Call(f, id, true, false, true, true)) or 0
end

-- usual unit price: our AH browse > Trader's AH prices > Auctionator
local function Price(id)
    local s = S() or {}
    local seen = s.crateSeen and s.crateSeen[id]
    if seen and seen.p and seen.p > 0 then return seen.p, "ah" end
    local ap = s.ahPrice and s.ahPrice[id]
    if type(ap) == "table" and ap.p and ap.p > 0 then return ap.p, "ah" end
    local m = ns.Market and ns.Market.Mean and ns.Market:Mean(id)
    if m and m > 0 then return m, "auctionator" end
end
C.Price = Price

-- a bundle with what the game says now: id, have, missing, cost
function C:Fill(b)
    b.id = Known()[b.canon]
    b.have = b.id and Have(b.id) or 0
    b.missing = math.max(0, b.qty - b.have)
    local p = b.id and Price(b.id)
    b.unit = p
    b.cost = (b.missing == 0) and 0 or (p and b.missing * p) or nil
    return b
end

-- the crates in the bags: { { id, name, count, bundles = {...} } }
function C:Crates()
    local list, seen = {}, {}
    if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return list end
    Slots(0, BagLast(), function(bag, slot, info)
        local id = info.itemID
        if seen[id] then seen[id].count = seen[id].count + (info.stackCount or 1); return end
        local _, _, _, _, _, classID = Call(C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant, id)
        if classID ~= 0 then return end            -- crates are consumables (class 0/8 in game)
        local data = Call(C_TooltipInfo.GetBagItem, bag, slot)
        local bundles = C.Parse(type(data) == "table" and data.lines or nil)
        if bundles then
            local e = { id = id, name = LinkName(info) or ("#" .. id), count = info.stackCount or 1, bundles = bundles,
                icon = info.iconFileID, quality = info.quality }
            for _, b in ipairs(bundles) do C:Fill(b) end
            -- the cheapest to complete first (done = 0), unknown price last
            table.sort(bundles, function(a, b2)
                local ac, bc = a.cost or math.huge, b2.cost or math.huge
                if ac ~= bc then return ac < bc end
                return a.name < b2.name
            end)
            seen[id] = e
            list[#list + 1] = e
        end
    end)
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

---------------------------------------------------------------------------
-- Tooltip of a crate: "you have x/y" per bundle (lines only, never Show)
---------------------------------------------------------------------------
local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:0|t "
local function BundleLine(b)
    if b.missing == 0 then
        return CHECK .. ("|cff40ff40%d/%d %s|r"):format(math.min(b.have, b.qty), b.qty, b.name), ""
    end
    local left = ("|cffffffff%d/%d|r %s"):format(b.have, b.qty, b.name)
    if not b.id then return left, "|cff909090" .. L.CRATE_UNKNOWN .. "|r" end
    if b.cost then return left, L.CRATE_MISSING_COST:format(b.missing, Money(b.cost)) end
    return left, L.CRATE_MISSING:format(b.missing)
end
C.BundleLine = BundleLine

function C.OnTooltip(tt, data)
    local s = S()
    if not (s and s.crateTip ~= false and tt and tt.AddLine and type(data) == "table") then return end
    if tt.IsForbidden and tt:IsForbidden() then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local bundles = C.Parse(data.lines)
    if not bundles then return end
    for _, b in ipairs(bundles) do C:Fill(b) end
    table.sort(bundles, function(a, b2) return (a.cost or math.huge) < (b2.cost or math.huge) end)
    tt:AddLine(" ")
    tt:AddLine(L.CRATE_TIP_HEAD, 0.2, 1, 0.6)
    for i, b in ipairs(bundles) do
        local left, right = BundleLine(b)
        if i == 1 and b.cost and b.missing > 0 then left = left .. " |cffffd100" .. L.CRATE_CHEAPEST .. "|r" end
        if tt.AddDoubleLine then tt:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1) else tt:AddLine(left .. "  " .. right) end
    end
end

---------------------------------------------------------------------------
-- Auction House: one browse per bundle; results teach names and prices
---------------------------------------------------------------------------
-- the word to search for: the longest one that is not a plural ("Mithril", "Runatrama")
local function SearchWord(name)
    local best, alt, altLen = nil, nil, 0
    for w in name:gmatch("[^%s%-]+") do
        if #w >= 4 then
            if not w:find("s$") then
                if not best or #w > #best then best = w end
            elseif #w > altLen then alt, altLen = (w:gsub("s$", "")), #w end
        end
    end
    return best or alt or name
end
C.SearchWord = SearchWord

local queue, wanted = nil, {}
local searchFor          -- the bundle of the last "Search" click (its results teach the item)
local function AHOpen() return AuctionHouseFrame and AuctionHouseFrame:IsShown() end

local function ReadBrowse()
    local res = Call(C_AuctionHouse and C_AuctionHouse.GetBrowseResults)
    if type(res) ~= "table" then return end
    local s = S()
    if not s then return end
    s.crateSeen = s.crateSeen or {}
    for _, r in ipairs(res) do
        local id = type(r.itemKey) == "table" and r.itemKey.itemID
        local key = id and Call(C_AuctionHouse.GetItemKeyInfo, r.itemKey)   -- the AH's own name (item maybe not cached yet)
        local name = id and (ItemName(id) or (type(key) == "table" and key.itemName) or nil)
        local k = name and C.Canon(name)
        if k and wanted[k] then
            Known()[k] = id
            if r.minPrice and r.minPrice > 0 then s.crateSeen[id] = { p = r.minPrice, t = time() } end
        end
    end
end

-- queue entries: { text, canon, alt }. alt = the name as the crate writes it,
-- tried next when the singular found nothing (some items ARE named like a
-- plural: "Lágrimas-de-arthas").
local lastQ
local function NextQuery()
    if not queue then return end
    if lastQ and lastQ.alt and not Known()[lastQ.canon] then
        table.insert(queue, 1, { text = lastQ.alt, canon = lastQ.canon })
    end
    local q = table.remove(queue, 1)
    lastQ = q
    if not q or not AHOpen() then
        queue = nil
        C:Render()
        if ns.Say then ns.Say(L.CRATE_PRICES_DONE) end
        return
    end
    local sorts = {}
    if Enum and Enum.AuctionHouseSortOrder then sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } } end
    Call(C_AuctionHouse.SendBrowseQuery, { searchString = q.text, sorts = sorts, filters = {}, itemClassFilters = {} })
    C_Timer.After(2, NextQuery)        -- the AH throttles queries: one every 2 s
end

-- crateID: only that crate's bundles (its own "Search prices" button); nil = every crate
function C:UpdatePrices(crateID)
    if not AHOpen() then if ns.Say then ns.Say(L.CRATE_NEED_AH) end; return end
    if queue then return end
    queue, wanted, lastQ = {}, {}, nil
    local words = {}
    for _, c in ipairs(C:Crates()) do
        for _, b in ipairs((not crateID or c.id == crateID) and c.bundles or {}) do
            wanted[b.canon] = true
            local w = (b.id and ItemName(b.id)) or C.Singular(b.name)   -- the whole name, singular
            if not words[w] then
                words[w] = true
                queue[#queue + 1] = { text = w, canon = b.canon, alt = (not b.id and w ~= b.name) and b.name or nil }
            end
        end
    end
    C:Render()
    NextQuery()
end

-- the game's own Buy tab searched for this bundle (you buy there yourself)
function C:SearchAH(b)
    if not AHOpen() then if ns.Say then ns.Say(L.CRATE_NEED_AH) end; return end
    local ahf = AuctionHouseFrame
    if ahf.SetDisplayMode and AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.Buy then
        pcall(ahf.SetDisplayMode, ahf, AuctionHouseFrameDisplayMode.Buy)
    end
    local bar = ahf.SearchBar
    local box = bar and bar.SearchBox
    if not (box and box.SetText) then return end
    local known = b.id and ItemName(b.id)
    local first = known or C.Singular(b.name)
    box:SetText(first)
    if bar.StartSearch then pcall(bar.StartSearch, bar) end
    if known then return end
    -- item not known yet: its results teach it; nothing found in the singular ->
    -- the name as the crate writes it (some items are named like a plural)
    b.canon = b.canon or C.Canon(b.name)
    wanted[b.canon] = true
    searchFor = b
    C_Timer.After(1.5, function()
        if searchFor ~= b then return end
        searchFor = nil
        if Known()[b.canon] or first == b.name or not AHOpen() then C:Render(); return end
        searchFor = b              -- before the search: its results may come at once
        box:SetText(b.name)
        if bar.StartSearch then pcall(bar.StartSearch, bar) end
        C_Timer.After(1.5, function() if searchFor == b then searchFor = nil; C:Render() end end)
    end)
end

---------------------------------------------------------------------------
-- The list, drawn in a "view": the standalone window (/tr crates) or the
-- "Waylaid crates" main tab of the Auction House panel (Flip.lua)
---------------------------------------------------------------------------
local frame          -- standalone window
local views = {}     -- every view built: { root, content, rows, note, prices, status }
C.views = views     -- (tests)

-- one cell: a font string right-aligned in a column that ends `right` px from the row's right edge
local function Cell(row, right, width, font)
    local fs = row:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetPoint("RIGHT", row, "RIGHT", -right, 0)
    fs:SetWidth(width)
    fs:SetJustifyH("RIGHT")
    fs:SetWordWrap(false)
    return fs
end

local function GetRow(v, i)
    if v.rows[i] then return v.rows[i] end
    local row = CreateFrame("Frame", nil, v.content)
    row:SetHeight(ROW)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(1, 1, 1, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("LEFT", 4, 0)
    row.btn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.btn:SetSize(COL_BTN - 4, 20)
    row.btn:SetPoint("RIGHT", -2, 0)
    row.btn:SetScript("OnClick", function(self) if self.b then C:SearchAH(self.b) end end)
    local x = COL_BTN + 4
    row.cost = Cell(row, x, COL_COST - 6); x = x + COL_COST
    row.unit = Cell(row, x, COL_UNIT - 6); x = x + COL_UNIT
    row.miss = Cell(row, x, COL_MISS - 6); x = x + COL_MISS
    row.have = Cell(row, x, COL_HAVE - 6); x = x + COL_HAVE
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", 26, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", -x, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    -- a crate's own row: its name over the whole width
    -- a crate's own row: "Search prices" for its bundles only
    row.cbtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.cbtn:SetSize(130, 20)
    row.cbtn:SetPoint("RIGHT", -2, 0)
    row.cbtn:SetScript("OnClick", function(self) if self.crate then C:UpdatePrices(self.crate) end end)
    row.cbtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.CRATE_PRICES_ONE, 1, 0.82, 0)
        GameTooltip:AddLine(AHOpen() and L.CRATE_PRICES_ONE_TIP or L.CRATE_NEED_AH, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    row.cbtn:SetScript("OnLeave", GameTooltip_Hide)
    row.head = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.head:SetPoint("LEFT", 26, 0)
    row.head:SetPoint("RIGHT", row.cbtn, "LEFT", -6, 0)
    row.head:SetJustifyH("LEFT")
    row.head:SetWordWrap(false)
    v.rows[i] = row
    return row
end

-- the inside of a view on `root` (note, column labels, list, "Update prices")
local function BuildView(root, name, top)
    local v = { root = root, rows = {} }
    -- header: a band in the theme's colour, a big crate icon, the title, a
    -- summary (crates, ready to turn in, cost of the cheapest bundles) and a hint
    local HEAD = 62
    local band = root:CreateTexture(nil, "BORDER")
    band:SetPoint("TOPLEFT", 4, -top)
    band:SetPoint("TOPRIGHT", -4, -top)
    band:SetHeight(HEAD)
    if ns.Theme then ns.Theme:Skin(band, "accent", 0.16) else band:SetColorTexture(1, 0.82, 0, 0.12) end
    local edge = root:CreateTexture(nil, "ARTWORK")
    edge:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, 0)
    edge:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT", 0, 0)
    edge:SetHeight(1)
    if ns.Theme then ns.Theme:Skin(edge, "accent", 0.7) else edge:SetColorTexture(1, 0.82, 0, 0.7) end
    v.hIcon = root:CreateTexture(nil, "ARTWORK")
    v.hIcon:SetSize(44, 44)
    v.hIcon:SetPoint("LEFT", band, "LEFT", 10, 0)
    v.hIcon:SetTexture("Interface\\Icons\\INV_Crate_01")
    v.hIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    v.hTitle = root:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    v.hTitle:SetPoint("TOPLEFT", v.hIcon, "TOPRIGHT", 10, -1)
    v.hTitle:SetJustifyH("LEFT")
    if ns.Theme then ns.Theme:Skin(v.hTitle, "title") end
    v.hSum = root:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    v.hSum:SetPoint("TOPLEFT", v.hTitle, "BOTTOMLEFT", 0, -3)
    v.hSum:SetPoint("RIGHT", band, "RIGHT", -10, 0)
    v.hSum:SetJustifyH("LEFT")
    v.hSum:SetWordWrap(false)
    v.note = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    v.note:SetPoint("TOPLEFT", v.hSum, "BOTTOMLEFT", 0, -3)
    v.note:SetPoint("RIGHT", band, "RIGHT", -10, 0)
    v.note:SetJustifyH("LEFT")
    v.note:SetWordWrap(false)
    top = top + HEAD - 22      -- what follows (labels, list) starts under the header
    -- column labels, fixed above the list (same columns as the rows)
    local labels = CreateFrame("Frame", nil, root)
    labels:SetPoint("TOPLEFT", 6, -(top + 30))
    labels:SetPoint("TOPRIGHT", -6, -(top + 30))
    labels:SetHeight(18)
    local line = labels:CreateTexture(nil, "ARTWORK")
    line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    if ns.Theme then ns.Theme:Skin(line, "accent", 0.5) else line:SetColorTexture(1, 0.82, 0, 0.5) end
    local x = COL_BTN + 4
    v.lCost = Cell(labels, x, COL_COST - 6, "GameFontNormalSmall"); x = x + COL_COST
    v.lUnit = Cell(labels, x, COL_UNIT - 6, "GameFontNormalSmall"); x = x + COL_UNIT
    v.lMiss = Cell(labels, x, COL_MISS - 6, "GameFontNormalSmall"); x = x + COL_MISS
    v.lHave = Cell(labels, x, COL_HAVE - 6, "GameFontNormalSmall"); x = x + COL_HAVE
    v.lName = labels:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    v.lName:SetPoint("LEFT", 26, 0)
    v.lName:SetJustifyH("LEFT")
    local scroll = CreateFrame("ScrollFrame", nil, root)
    scroll:SetPoint("TOPLEFT", 6, -(top + 52))
    scroll:SetPoint("BOTTOMRIGHT", -6, 40)
    scroll:EnableMouseWheel(true)
    v.scroll = scroll
    v.content = CreateFrame("Frame", nil, scroll)
    v.content:SetSize(W - 24, 1)
    scroll:SetScrollChild(v.content)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local max = math.max(0, v.content:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.min(math.max(self:GetVerticalScroll() - delta * ROW * 2, 0), max))
    end)
    -- the list as wide as what shows of it (the root has no size until it is placed)
    scroll:SetScript("OnSizeChanged", function(self, w) if w and w > 0 then v.content:SetWidth(w) end end)
    v.prices = CreateFrame("Button", name .. "Prices", root, "UIPanelButtonTemplate")
    v.prices:SetSize(180, 24)
    v.prices:SetPoint("BOTTOMLEFT", 10, 10)
    v.prices:SetScript("OnClick", function() C:UpdatePrices() end)
    v.status = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    -- outside the Auction House: no search buttons, this notice in their place
    v.away = root:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    v.away:SetPoint("BOTTOMLEFT", 14, 14)
    v.away:SetPoint("RIGHT", -14, 0)
    v.away:SetJustifyH("LEFT")
    v.status:SetPoint("LEFT", v.prices, "RIGHT", 8, 0)
    v.status:SetPoint("RIGHT", -10, 0)
    v.status:SetJustifyH("LEFT")
    views[#views + 1] = v
    return v
end

local function Build()
    frame = CreateFrame("Frame", "MilkshaksonTraderCrates", UIParent, "BackdropTemplate")
    frame:SetSize(W, H)
    frame:SetPoint("CENTER", 220, 0)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        frame:SetBackdropColor(0, 0, 0, 0.92)
    end
    if ns.Theme then ns.Theme:Skin(frame, "window", 200) end
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    if MilkshaksonUI and MilkshaksonUI.Fit then MilkshaksonUI:Fit(frame) end
    tinsert(UISpecialFrames, "MilkshaksonTraderCrates")
    local t = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("TOPLEFT", 12, -10)
    t:SetText(L.CRATE_TITLE)
    if ns.Theme then ns.Theme:Skin(t, "title") end
    if ns.TitleBar then ns:TitleBar(frame, "MilkshaksonTraderCratesClose") end
    frame.view = BuildView(frame, "MilkshaksonTraderCrates", TOP)
    frame:SetScript("OnShow", function() C:LearnBags(false); C:Render() end)
    frame:Hide()
end

local function Draw(v, crates)
    -- header: what you have and what completing costs (cheapest bundle of each crate)
    local n, ready, total, unknown = 0, 0, 0, false
    for _, c in ipairs(crates) do
        n = n + c.count
        local b1 = c.bundles[1]
        if b1 and b1.missing == 0 then ready = ready + 1
        elseif b1 and b1.cost then total = total + b1.cost
        else unknown = true end
    end
    v.hTitle:SetText(L.CRATE_TITLE)
    if crates[1] and crates[1].icon then v.hIcon:SetTexture(crates[1].icon) end
    local parts = { L.CRATE_SUM_N:format(n) }
    if ready > 0 then parts[#parts + 1] = "|cff40ff40" .. L.CRATE_SUM_READY:format(ready) .. "|r" end
    if total > 0 then parts[#parts + 1] = L.CRATE_SUM_COST:format(Money(total)) .. (unknown and (" |cff909090" .. L.CRATE_SUM_UNKNOWN .. "|r") or "") end
    v.hSum:SetText(n > 0 and table.concat(parts, "  |cff808080·|r  ") or L.CRATE_NONE)
    v.note:SetText(L.CRATE_NOTE)
    v.lName:SetText(L.CRATE_COL_BUNDLE)
    v.lHave:SetText(L.CRATE_COL_HAVE)
    v.lMiss:SetText(L.CRATE_COL_MISS)
    v.lUnit:SetText(L.CRATE_COL_UNIT)
    v.lCost:SetText(L.CRATE_COL_COST)
    v.prices:SetText(queue and L.CRATE_PRICES_BUSY or L.CRATE_PRICES)
    local open = AHOpen() and true or false
    v.prices:SetEnabled(not queue)
    v.prices:SetShown(open)
    v.status:SetText("")
    v.away:SetText(open and "" or ("|TInterface\\Icons\\INV_Misc_Coin_02:16:16:0:0|t " .. L.CRATE_VISIT_AH))
    local sw = v.scroll and v.scroll:GetWidth()
    if sw and sw > 0 then v.content:SetWidth(sw) end
    local i, y = 0, 0
    local function Place(r, h)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", v.content, "TOPLEFT", 0, -y); r:SetPoint("TOPRIGHT", v.content, "TOPRIGHT", 0, -y)
        r:Show()
        y = y + h
    end
    local function Blank(r)
        r.text:SetText(""); r.head:SetText(""); r.have:SetText(""); r.miss:SetText("")
        r.unit:SetText(""); r.cost:SetText(""); r.btn:Hide(); r.btn.b = nil; r.icon:Hide()
        r.cbtn:Hide(); r.cbtn.crate = nil
        r.bg:SetColorTexture(1, 1, 1, 0)
    end
    for _, c in ipairs(crates) do
        i = i + 1
        local row = GetRow(v, i)
        Blank(row)
        row.icon:SetTexture(c.icon); row.icon:Show()
        row.head:SetText(c.name .. (c.count > 1 and (" |cffffffffx" .. c.count .. "|r") or ""))
        row.cbtn:SetText(queue and L.CRATE_PRICES_BUSY or L.CRATE_PRICES_ONE)
        row.cbtn.crate = c.id
        row.cbtn:SetEnabled(not queue)
        row.cbtn:SetShown(open)
        Place(row, ROW + 4)
        for k, b in ipairs(c.bundles) do
            i = i + 1
            local r = GetRow(v, i)
            Blank(r)
            local done = b.missing == 0
            local best = k == 1 and b.cost and b.missing > 0
            r.text:SetText((done and CHECK or "") .. (best and ("|cffffd100" .. b.name .. "|r") or b.name))
            r.have:SetText(("|cff%s%d/%d|r"):format(done and "40ff40" or "ffffff", math.min(b.have, b.qty), b.qty))
            r.miss:SetText(done and "|cff40ff40-|r" or tostring(b.missing))
            r.unit:SetText(b.unit and Money(b.unit) or "|cff909090?|r")
            r.cost:SetText(done and ("|cff40ff40" .. L.CRATE_DONE .. "|r") or (b.cost and Money(b.cost)) or "|cff909090?|r")
            if best then r.bg:SetColorTexture(1, 0.82, 0, 0.08) elseif k % 2 == 0 then r.bg:SetColorTexture(1, 1, 1, 0.03) end
            r.btn:SetText(L.CRATE_SEARCH)
            r.btn.b = b
            r.btn:SetShown(open and not done)
            Place(r, ROW)
        end
        y = y + 8
    end
    if #crates == 0 then
        i = i + 1
        local r = GetRow(v, i)
        Blank(r)
        r.head:SetText(L.CRATE_NONE)
        Place(r, ROW)
    end
    for j = i + 1, #v.rows do v.rows[j]:Hide(); v.rows[j].btn.b = nil end
    v.content:SetHeight(math.max(y, 1))
end

function C:Render()
    local crates
    for _, v in ipairs(views) do
        if v.root:IsShown() and (not v.root.IsVisible or v.root:IsVisible()) then
            crates = crates or C:Crates()
            Draw(v, crates)
        end
    end
end

function C:Toggle()
    if not frame then Build() end
    if frame:IsShown() then frame:Hide() else frame:Show(); frame:Raise() end
end

---------------------------------------------------------------------------
-- The Auction House panel: two main tabs under it, like the game's own
-- windows (Character / Reputation...): "Buy & resell" and "Waylaid crates".
-- The crates tab covers the panel's content with the crate list.
---------------------------------------------------------------------------
local panelView, mainTabs
function C:MainTab(key)
    local s = S()
    if s then s.ahMain = key end
    local p = panelView and panelView.panel
    if not p then return end
    panelView.root:SetShown(key == "crates")
    -- the panel's title follows the tab (Flip.lua keeps its font string in panel.titleText)
    local tt = rawget(p, "titleText")
    if tt then tt:SetText(key == "crates" and L.CRATE_PANEL_TITLE or L.AH_TITLE) end
    for k, b in pairs(mainTabs or {}) do
        local on = k == key
        if rawget(b, "real") then
            pcall(on and PanelTemplates_SelectTab or PanelTemplates_DeselectTab, b)
        else
            if on then b:LockHighlight() else b:UnlockHighlight() end
            b:SetAlpha(on and 1 or 0.65)
        end
    end
    if key == "crates" then C:LearnBags(false); C:Render() end
end

function C:Attach(panel)
    if panelView or not panel then return end
    -- the crates view: over the panel's content (title bar stays), under the beta card
    local root = CreateFrame("Frame", "MilkshaksonTraderAHCrates", panel)
    root:SetPoint("TOPLEFT", 4, -28)
    root:SetPoint("BOTTOMRIGHT", -4, 4)
    root:SetFrameLevel(panel:GetFrameLevel() + 40)
    root:EnableMouse(true)
    local bg = root:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.02, 0.02, 0.03, 0.97)
    panelView = BuildView(root, "MilkshaksonTraderAHCrates", 6)
    panelView.panel = panel
    root:SetScript("OnShow", function() C:Render() end)
    root:Hide()
    -- the two main tabs, under the panel (the game's bottom tab template when it has it)
    mainTabs = {}
    local function Tab(key, label, anchor)
        local name = "MilkshaksonTraderAHMain" .. key
        local tpl = PanelTemplates_SelectTab and C_XMLUtil and C_XMLUtil.GetTemplateInfo
            and C_XMLUtil.GetTemplateInfo("PanelTabButtonTemplate")
        local b = tpl and CreateFrame("Button", name, panel, "PanelTabButtonTemplate")
        local real = b and rawget(b, "LeftActive") ~= nil
        if not real then
            b = b or CreateFrame("Button", name, panel, "UIPanelButtonTemplate")
            b:SetSize(170, 24)
        else
            b.real = true
        end
        -- side by side with a small gap, the same width (they overlapped with the game's -14 offset)
        if anchor then b:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
        else b:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 10, real and 2 or -2) end
        b:SetText(label)
        if real and PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 0, 180) end
        b:SetScript("OnClick", function() C:MainTab(key) end)
        mainTabs[key] = b
        return b
    end
    local t1 = Tab("trade", L.CRATE_MAIN_TRADE)
    Tab("crates", L.CRATE_MAIN_CRATES, t1)
    C:MainTab((S() or {}).ahMain == "crates" and "crates" or "trade")
end

---------------------------------------------------------------------------
-- A crate button above the open backpack (only while crates are in the bags):
-- click = the crates window, anywhere (option crateBag, on)
---------------------------------------------------------------------------
local bagBtn
local BAG_HOSTS = { "ContainerFrameCombinedBags", "ContainerFrame1" }

local function BagTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(L.CRATE_TITLE, 1, 0.82, 0)
    local n, ready = 0, 0
    for _, c in ipairs(C:Crates()) do
        n = n + c.count
        if c.bundles[1] and c.bundles[1].missing == 0 then ready = ready + 1 end
    end
    GameTooltip:AddLine(L.CRATE_SUM_N:format(n) .. (ready > 0 and ("  |cff40ff40" .. L.CRATE_SUM_READY:format(ready) .. "|r") or ""), 1, 1, 1)
    GameTooltip:AddLine(L.CRATE_BAG_TIP, 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
end

function C:SyncBag()
    local s = S()
    local host
    for _, n in ipairs(BAG_HOSTS) do
        local f = _G[n]
        if f and f.IsShown and f:IsShown() then host = f; break end
    end
    local crates = (host and s and s.crateBag ~= false) and C:Crates() or {}
    if #crates == 0 then if bagBtn then bagBtn:Hide() end; return end
    if not bagBtn then
        bagBtn = CreateFrame("Button", "MilkshaksonTraderCrateBag", UIParent)
        bagBtn:SetSize(24, 24)
        bagBtn:SetFrameStrata("HIGH")
        bagBtn.icon = bagBtn:CreateTexture(nil, "ARTWORK")
        bagBtn.icon:SetAllPoints()
        bagBtn.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        bagBtn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        bagBtn:SetScript("OnClick", function() C:Toggle() end)
        bagBtn:SetScript("OnEnter", BagTip)
        bagBtn:SetScript("OnLeave", GameTooltip_Hide)
    end
    bagBtn.icon:SetTexture(crates[1].icon or "Interface\\Icons\\INV_Crate_01")
    bagBtn:ClearAllPoints()
    -- left of ReadyQuests' quest icon (that one sits at -4)
    bagBtn:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", -32, 2)
    bagBtn:Show()
end

local hookedBags = {}
local function HookBags()
    for _, n in ipairs(BAG_HOSTS) do
        local f = _G[n]
        if f and f.HookScript and not hookedBags[n] then
            hookedBags[n] = true
            f:HookScript("OnShow", function() C:SyncBag() end)
            f:HookScript("OnHide", function() C:SyncBag() end)
        end
    end
end

---------------------------------------------------------------------------
-- Events: names from the bags / bank, AH results, redraw
---------------------------------------------------------------------------
local due = false
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event)
    if not S() then return end
    if event == "BANKFRAME_OPENED" then
        C:LearnBags(true)
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        if queue or searchFor then ReadBrowse() end
        return
    elseif event == "AUCTION_HOUSE_CLOSED" then
        queue = nil
    end
    if due then return end
    due = true
    C_Timer.After(1, function()
        due = false
        if event == "PLAYER_LOGIN" then HookBags() end
        if event == "BAG_UPDATE_DELAYED" or event == "PLAYER_LOGIN" then C:LearnBags(false); C:SyncBag() end
        C:Render()
    end)
end)

---------------------------------------------------------------------------
-- Diagnostic: the raw tooltip lines (/tr debug crates)
---------------------------------------------------------------------------
function C.TipLines(bag, slot)
    local TI = C_TooltipInfo
    local data = TI and TI.GetBagItem and Call(TI.GetBagItem, bag, slot)
    local out = {}
    for _, l in ipairs(type(data) == "table" and data.lines or {}) do
        local left, right = l.leftText, l.rightText
        if (left and issecret(left)) or (right and issecret(right)) then
            out[#out + 1] = "<secret>"
        else
            out[#out + 1] = tostring(left or "") .. ((right and right ~= "") and (" | " .. tostring(right)) or "")
                .. (l.type and (" {t" .. tostring(l.type) .. "}") or "")
        end
    end
    return out
end

local function Bundleish(s)
    s = Clean(s)
    return s:match("^%s*%d+%s*[xX×]?%s+%S") or s:match("%S%s+[xX×]%s*%d+%s*$") or s:match("%(%s*%d+%s*/%s*%d+%s*%)")
        or s:match("%d+%s*/%s*%d+") ~= nil
end

function C:Debug()
    local lines, saved = {}, {}
    lines[#lines + 1] = ("C_TooltipInfo.GetBagItem: %s"):format(tostring(C_TooltipInfo and C_TooltipInfo.GetBagItem ~= nil))
    local seen = {}
    Slots(0, BagLast(), function(bag, slot, info)
        local id = info.itemID
        if seen[id] then return end
        local _, _, _, _, _, classID, subClassID = Call(C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant, id)
        -- weapons and armour never ("1 - 3 damage", "Durability 20 / 20" look like bundles);
        -- every Miscellaneous item, everything in the reagent bag, anything with 2+ bundle lines
        local gear = classID == 2 or classID == 4
        local tip = (not gear) and C.TipLines(bag, slot) or {}
        local n = 0
        for _, t in ipairs(tip) do if Bundleish(t) then n = n + 1 end end
        if not gear and (n >= 2 or classID == 15 or bag == REAGENT_BAG) then
            seen[id] = true
            lines[#lines + 1] = ("#%d %s  class=%s/%s  bag=%d slot=%d  count=%s"):format(id,
                (tostring(info.hyperlink or "?"):gsub("|", "||")), tostring(classID), tostring(subClassID), bag, slot,
                tostring(info.stackCount))
            for i, t in ipairs(tip) do lines[#lines + 1] = ("   %d: %s"):format(i, (t:gsub("|", "||"))) end
            saved[#saved + 1] = { id = id, tip = tip }
        end
    end)
    -- what the reader makes of them
    for _, c in ipairs(C:Crates()) do
        lines[#lines + 1] = ("crate #%d %s:"):format(c.id, c.name)
        for _, b in ipairs(c.bundles) do
            lines[#lines + 1] = ("   %d x %s  canon=%s  item=%s  have=%d  price=%s"):format(b.qty, b.name, b.canon,
                tostring(b.id), b.have, tostring(b.unit))
        end
    end
    if #saved == 0 then lines[#lines + 1] = L.CRATE_DBG_NONE end
    local db = S()
    if db then db.crateDebug = { at = date and date("%Y-%m-%d %H:%M:%S") or "", locale = GetLocale and GetLocale(), crates = saved } end
    return lines
end

function C:ShowDebug()
    ns:ShowText(L.CRATE_DBG_TITLE, table.concat(C:Debug(), "\n"))
end
