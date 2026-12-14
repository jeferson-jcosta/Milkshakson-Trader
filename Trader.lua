-- Milkshakson - Trader
-- History of your trades with other players: what you gave, what you
-- received, with whom, where and when.
local ADDON, ns = ...
local L = ns.L
local Store = ns.Store

local PREFIX = "|cff33ff99[Trader]|r "

-- Messages: the chat, plus the "Milkshakson-Addons" conversation in Milkshakson-Phone when it
-- is installed (optional; the phone hides the game's chat window).
local function Say(msg)
    print(PREFIX .. msg)
    if type(MilkshaksonPhone_AddonMessage) == "function" then
        pcall(MilkshaksonPhone_AddonMessage, "Trader", msg)
    end
end
ns.Say = Say

-- Auction House purchases and sales: the chat, plus Milkshakson-Phone's Auction House
-- conversation when it has one (else the Milkshakson-Addons one).
function ns.AuctionSay(msg)
    if type(MilkshaksonPhone_AuctionMessage) ~= "function" then return Say(msg) end
    print(PREFIX .. msg)
    pcall(MilkshaksonPhone_AuctionMessage, "Trader: " .. msg)
end
local W, H = 540, 500
local ROW_H = 20

local settings
local frame, scroll, content, search, totals, empty
local rows = {}
local list = {}
-- history filters and header (type, period, custom dates): one table, the
-- main chunk is near Lua's 200-locals limit
local hist = {}

local COIN_G = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local COIN_S = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COIN_C = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
-- money as in the bags: coin icons, never "1g 2s 3c"
local function Money(c)
    c = math.floor(math.abs(tonumber(c) or 0) + 0.5)
    local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = (BreakUpLargeNumbers and BreakUpLargeNumbers(g) or g) .. COIN_G end
    if g > 0 or s > 0 then t[#t + 1] = s .. COIN_S end
    t[#t + 1] = cp .. COIN_C
    return table.concat(t, " ")
end
ns.Money = Money

local function SignedMoney(c)
    if (c or 0) > 0 then return "|cff40ff40+|r" .. Money(c) end
    if (c or 0) < 0 then return "|cffff4040-|r" .. Money(c) end
    return Money(0)
end

local function Ago(t)
    local d = time() - (t or 0)
    if d < 3600 then return L.AGO_MIN:format(math.max(1, math.floor(d / 60))) end
    if d < 86400 then return L.AGO_H:format(math.floor(d / 3600)) end
    return L.AGO_D:format(math.floor(d / 86400))
end

-- "2x [Linen Cloth], [Bolt] + 10s" (links when known).
local function Side(items, money, plain)
    local t = {}
    for _, it in ipairs(items or {}) do
        local name = plain and (it.name or L.UNKNOWN) or (it.link or it.name or L.UNKNOWN)
        t[#t + 1] = ((it.n or 1) > 1 and (it.n .. "x ") or "") .. name
    end
    if (money or 0) > 0 then t[#t + 1] = Money(money) end
    return #t > 0 and table.concat(t, ", ") or L.NOTHING
end
ns.Side = Side

---------------------------------------------------------------------------
-- Popups
---------------------------------------------------------------------------
local function Popups()
    if not StaticPopupDialogs then return end
    StaticPopupDialogs.MILKSHAKSON_TRADER_NOTE = {
        text = "%s", button1 = OKAY or "OK", button2 = CANCEL or "Cancel",
        hasEditBox = true, maxLetters = 200, timeout = 0, whileDead = true, hideOnEscape = true,
        OnShow = function(self, id)
            local r = Store:Get(id)
            local eb = self.editBox or self.EditBox
            if eb then eb:SetText(r and r.note or ""); eb:HighlightText() end
        end,
        OnAccept = function(self, id)
            local eb = self.editBox or self.EditBox
            Store:SetNote(id, eb and eb:GetText() or "")
        end,
        EditBoxOnEnterPressed = function(self)
            local p = self:GetParent()
            Store:SetNote(p.data, self:GetText())
            p:Hide()
        end,
    }
    StaticPopupDialogs.MILKSHAKSON_TRADER_DELETE = {
        text = "%s", button1 = YES or "Yes", button2 = NO or "No",
        timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = function(_, id) Store:Delete(id) end,
    }
    StaticPopupDialogs.MILKSHAKSON_TRADER_CLEAR = {
        text = "%s", button1 = YES or "Yes", button2 = NO or "No",
        timeout = 0, whileDead = true, hideOnEscape = true, showAlert = true,
        OnAccept = function() Store:Clear(); Say(L.CLEARED) end,
    }
end

local function EditNote(r)
    if StaticPopup_Show then StaticPopup_Show("MILKSHAKSON_TRADER_NOTE", L.POPUP_NOTE:format(r.with or L.UNKNOWN), nil, r.id) end
end
local function AskDelete(r)
    if StaticPopup_Show then
        StaticPopup_Show("MILKSHAKSON_TRADER_DELETE",
            L.POPUP_DELETE:format(r.with or L.UNKNOWN, date("%d/%m %H:%M", r.created or 0)), nil, r.id)
    end
end
function ns:AskClear()
    if StaticPopup_Show then StaticPopup_Show("MILKSHAKSON_TRADER_CLEAR", L.POPUP_CLEAR) end
end

local function RowMenu(owner, r)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle(r.with or L.UNKNOWN)
            root:CreateButton(L.MENU_NOTE, function() EditNote(r) end)
            root:CreateButton(L.MENU_DELETE, function() AskDelete(r) end)
        end)
    elseif IsShiftKeyDown and IsShiftKeyDown() then
        AskDelete(r)
    else
        EditNote(r)
    end
end

---------------------------------------------------------------------------
-- Export window (the chat can't be copied)
---------------------------------------------------------------------------
local exportFrame
function ns:ShowExport()
    if not exportFrame then
        local f = CreateFrame("Frame", "MilkshaksonTraderExport", UIParent, "BackdropTemplate")
        f:SetSize(600, 360)
        f:SetPoint("CENTER")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        if f.SetBackdrop then
            f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
                insets = { left = 3, right = 3, top = 3, bottom = 3 } })
            f:SetBackdropColor(0, 0, 0, 0.92)
        end
        ns.Theme:Skin(f, "window", 200)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "MilkshaksonTraderExport")
        local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        t:SetPoint("TOPLEFT", 12, -10)
        f.title = t
        ns.Theme:Skin(t, "title")
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 0, 0)
        local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 10, -30)
        sf:SetPoint("BOTTOMRIGHT", -30, 10)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true)
        eb:SetAutoFocus(false)
        eb:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
        eb:SetWidth(550)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        sf:SetScrollChild(eb)
        f.edit = eb
        exportFrame = f
        ns.Theme:Skin(f, "tree")
    end
    exportFrame.title:SetText(ns.copyTitle or L.EXPORT_TITLE)
    local text = ns.copyText or Store:ExportCSV(Store:List(search and search:GetText() or "", not settings.historyAll))
    ns.copyTitle, ns.copyText = nil, nil
    exportFrame.edit:SetText(text)
    exportFrame:Show()
    exportFrame.edit:SetFocus()
    exportFrame.edit:HighlightText()
    return text
end

-- the same window with any text to copy (diagnostics)
function ns:ShowText(title, text)
    ns.copyTitle, ns.copyText = title, text
    return ns:ShowExport()
end

---------------------------------------------------------------------------
-- History window
---------------------------------------------------------------------------
local function RowTooltip(row)
    local r = row.rec
    if not (r and GameTooltip) then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText((r.with or L.UNKNOWN) .. (r.withRealm and r.withRealm ~= r.realm and ("-" .. r.withRealm) or ""))
    GameTooltip:AddLine(L.WHEN:format(date("%d/%m/%Y %H:%M", r.created or 0), r.zone or L.UNKNOWN), 0.8, 0.8, 0.8)
    if r.char then GameTooltip:AddLine(r.char, 0.6, 0.6, 0.6) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.GAVE, 1, 0.5, 0.5)
    GameTooltip:AddLine("  " .. Side(r.gave, r.gaveMoney), 1, 1, 1, true)
    GameTooltip:AddLine(L.GOT, 0.5, 1, 0.5)
    GameTooltip:AddLine("  " .. Side(r.got, r.gotMoney), 1, 1, 1, true)
    if r.service then
        local s = r.service
        local what = s.mine or s.theirs or L.UNKNOWN
        if s.enchant then what = what .. " (" .. L.ENCHANT:format(s.enchant) .. ")" end
        GameTooltip:AddLine(L.SERVICE:format(what), 0.6, 0.8, 1, true)
    end
    if r.note then GameTooltip:AddLine(L.NOTE:format(r.note), 1, 0.82, 0, true) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.TIP_ROW, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function GetRow(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    row:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    row:RegisterForClicks("AnyUp")
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    row.when = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.when:SetPoint("LEFT", 4, 0)
    row.when:SetWidth(70)
    row.when:SetJustifyH("LEFT")
    row.who = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.who:SetPoint("LEFT", 76, 0)
    row.who:SetWidth(90)
    row.who:SetJustifyH("LEFT")
    row.money = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.money:SetPoint("RIGHT", -4, 0)
    row.money:SetWidth(90)
    row.money:SetJustifyH("RIGHT")
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", 170, 0)
    row.text:SetPoint("RIGHT", row.money, "LEFT", -6, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", RowTooltip)
    row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" and self.rec then RowMenu(self, self.rec) end
    end)
    rows[i] = row
    return row
end

---------------------------------------------------------------------------
-- History: header (summary) and filters (type, period)
---------------------------------------------------------------------------
-- who it was with, in the addon's language for the Auction House / a vendor
function hist.With(r)
    if r.type == "ah_buy" or r.type == "ah_sale" then return L.AH_NAME end
    if r.type == "vendor_sale" then return L.VD_NPC end
    return r.with or L.UNKNOWN
end

-- what kind of record: player trade, Auction House, vendor
function hist.Kind(r)
    if r.type == "ah_buy" or r.type == "ah_sale" then return "ah" end
    if r.type == "vendor_sale" then return "vendor" end
    return "player"
end

-- "dd/mm/yyyy" -> time at 00:00 of that day (nil when not a date)
function hist.ParseDate(text)
    local d, m, y = tostring(text or ""):match("^%s*(%d%d?)/(%d%d?)/(%d%d%d?%d?)%s*$")
    d, m, y = tonumber(d), tonumber(m), tonumber(y)
    if not (d and m and y) or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    if y < 100 then y = 2000 + y end
    return time({ year = y, month = m, day = d, hour = 0, min = 0, sec = 0 })
end

-- the period chosen: from, to (times; nil = open)
function hist.Range()
    local p = settings.histPeriod or "all"
    local now = time()
    local t = date("*t", now)
    local midnight = time({ year = t.year, month = t.month, day = t.day, hour = 0, min = 0, sec = 0 })
    if p == "today" then return midnight, nil end
    if p == "7d" then return midnight - 6 * 86400, nil end
    if p == "30d" then return midnight - 29 * 86400, nil end
    if p == "month" then return time({ year = t.year, month = t.month, day = 1, hour = 0, min = 0, sec = 0 }), nil end
    if p == "custom" then
        local from = hist.ParseDate(settings.histFrom)
        local to = hist.ParseDate(settings.histTo)
        return from, to and (to + 86400 - 1) or nil      -- the end date counts whole
    end
    return nil, nil
end

function hist.Filter(src)
    local kind = settings.histKind or "all"
    local from, to = hist.Range()
    local out = {}
    for _, r in ipairs(src) do
        local c = r.created or 0
        if (kind == "all" or hist.Kind(r) == kind) and (not from or c >= from) and (not to or c <= to) then
            out[#out + 1] = r
        end
    end
    return out
end

-- header: a band in the theme's colours, big icon, title, the totals of what
-- is listed (trades, received, paid, balance) and what is being shown
function hist.BuildHeader(f)
    local band = f:CreateTexture(nil, "BORDER")
    band:SetPoint("TOPLEFT", 4, -30)
    band:SetPoint("TOPRIGHT", -4, -30)
    band:SetHeight(62)
    ns.Theme:Skin(band, "accent", 0.16)
    local edge = f:CreateTexture(nil, "ARTWORK")
    edge:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, 0)
    edge:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT", 0, 0)
    edge:SetHeight(1)
    ns.Theme:Skin(edge, "accent", 0.7)
    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(44, 44)
    icon:SetPoint("LEFT", band, "LEFT", 10, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Note_02")
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    hist.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hist.title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -1)
    ns.Theme:Skin(hist.title, "title")
    hist.sum = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hist.sum:SetPoint("TOPLEFT", hist.title, "BOTTOMLEFT", 0, -3)
    hist.sum:SetPoint("RIGHT", band, "RIGHT", -10, 0)
    hist.sum:SetJustifyH("LEFT")
    hist.sum:SetWordWrap(false)
    hist.sub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hist.sub:SetPoint("TOPLEFT", hist.sum, "BOTTOMLEFT", 0, -3)
    hist.sub:SetPoint("RIGHT", band, "RIGHT", -10, 0)
    hist.sub:SetJustifyH("LEFT")
    hist.sub:SetWordWrap(false)
end

hist.PERIODS = { "all", "today", "7d", "30d", "month", "custom" }
hist.KINDS = { "all", "player", "ah", "vendor" }

function hist.Header(t)
    if not hist.title then return end
    hist.title:SetText(L.HIST_TITLE)
    local sep = "  |cff808080·|r  "
    hist.sum:SetText(L.HIST_SUM_N:format(t.n) .. sep .. L.HIST_SUM_GOT:format(Money(t.gotMoney)) .. sep
        .. L.HIST_SUM_PAID:format(Money(t.gaveMoney)) .. sep .. L.HIST_SUM_NET:format(SignedMoney(t.net)))
    local what = L["HIST_KIND_" .. (settings.histKind or "all")]
    local when = L["HIST_PERIOD_" .. (settings.histPeriod or "all")]
    if (settings.histPeriod or "all") == "custom" then
        when = L.HIST_RANGE:format(settings.histFrom or "...", settings.histTo or "...")
    end
    hist.sub:SetText(L.HIST_SHOWING_WHAT:format(what, when))
end

-- the list starts under the filters (one more row while custom dates show)
function hist.Layout()
    local custom = (settings.histPeriod or "all") == "custom"
    if hist.dates then hist.dates:SetShown(custom) end
    if hist.scroll then
        hist.scroll:ClearAllPoints()
        hist.scroll:SetPoint("TOPLEFT", 8, custom and -180 or -154)
        hist.scroll:SetPoint("BOTTOMRIGHT", -28, 28)
    end
end

function hist.Toggle(b, on)
    if on then b:LockHighlight() else b:UnlockHighlight() end
    b:SetAlpha(on and 1 or 0.6)
end

function hist.BuildFilters(f)
    -- type: All / Players / Auction House / Vendor
    local label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", 16, -132)
    label:SetText(L.HIST_KIND)
    hist.kinds = {}
    local prev
    for _, k in ipairs(hist.KINDS) do
        local b = CreateFrame("Button", "MilkshaksonTraderKind_" .. k, f, "UIPanelButtonTemplate")
        b:SetSize(72, 20)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("LEFT", label, "RIGHT", 6, 0) end
        b:SetText(L["HIST_KIND_" .. k])
        b:SetScript("OnClick", function() settings.histKind = k; hist.Sync(); ns.Refresh() end)
        hist.kinds[k] = b
        prev = b
    end
    -- period: a menu (since ever, today, 7 / 30 days, this month, custom dates)
    local pb = CreateFrame("Button", "MilkshaksonTraderPeriod", f, "UIPanelButtonTemplate")
    pb:SetSize(150, 20)
    pb:SetPoint("TOPRIGHT", -16, -130)
    pb:SetScript("OnClick", function(self)
        local function Set(v) settings.histPeriod = v; hist.Sync(); hist.Layout(); ns.Refresh() end
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(self, function(_, root)
                root:CreateTitle(L.HIST_PERIOD)
                for _, p in ipairs(hist.PERIODS) do
                    root:CreateRadio(L["HIST_PERIOD_" .. p], function() return (settings.histPeriod or "all") == p end, function() Set(p) end)
                end
            end)
        else      -- no menus in this client: cycle
            local cur = settings.histPeriod or "all"
            for i, p in ipairs(hist.PERIODS) do if p == cur then Set(hist.PERIODS[i % #hist.PERIODS + 1]); return end end
            Set("all")
        end
    end)
    hist.period = pb
    -- custom dates: from / to (dd/mm/yyyy), on their own row
    local dates = CreateFrame("Frame", nil, f)
    dates:SetPoint("TOPLEFT", 16, -154)
    dates:SetPoint("TOPRIGHT", -16, -154)
    dates:SetHeight(22)
    local function Box(name, key, anchor, text)
        local l = dates:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if anchor then l:SetPoint("LEFT", anchor, "RIGHT", 16, 0) else l:SetPoint("LEFT", 0, 0) end
        l:SetText(text)
        local eb = CreateFrame("EditBox", name, dates, "InputBoxTemplate")
        eb:SetSize(90, 20)
        eb:SetPoint("LEFT", l, "RIGHT", 10, 0)
        eb:SetAutoFocus(false)
        eb:SetMaxLetters(10)
        local function Commit(self)
            local v = self:GetText()
            settings[key] = (v ~= "" and hist.ParseDate(v)) and v or nil
            self:SetText(settings[key] or "")
            ns.Refresh()
        end
        eb:SetScript("OnEnterPressed", function(self) Commit(self); self:ClearFocus() end)
        eb:SetScript("OnEditFocusLost", Commit)
        eb:SetScript("OnEscapePressed", function(self) self:SetText(settings[key] or ""); self:ClearFocus() end)
        return eb
    end
    hist.from = Box("MilkshaksonTraderFrom", "histFrom", nil, L.HIST_FROM)
    hist.to = Box("MilkshaksonTraderTo", "histTo", hist.from, L.HIST_TO)
    local hint = dates:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("LEFT", hist.to, "RIGHT", 12, 0)
    hint:SetText(L.HIST_DATE_HINT)
    hist.dates = dates
    hist.Sync()
end

-- buttons and boxes show the saved choices
function hist.Sync()
    for k, b in pairs(hist.kinds or {}) do hist.Toggle(b, (settings.histKind or "all") == k) end
    if hist.period then hist.period:SetText(L.HIST_PERIOD .. ": " .. L["HIST_PERIOD_" .. (settings.histPeriod or "all")]) end
    if hist.from then hist.from:SetText(settings.histFrom or "") end
    if hist.to then hist.to:SetText(settings.histTo or "") end
end

local function Refresh()
    if not (frame and frame:IsShown()) then return end
    local filter = search:GetText() or ""
    local all = settings.historyAll and true or false
    if frame.allChars then frame.allChars:SetChecked(all) end
    list = hist.Filter(Store:List(filter, not all))
    for i, r in ipairs(list) do
        local row = GetRow(i)
        row.rec = r
        row.when:SetText(date("%d/%m %H:%M", r.created or 0))
        -- every character: whose trade it was, in grey, before the partner
        local with = hist.With(r)
        if all and r.char then
            row.who:SetText("|cff999999" .. r.char .. ":|r " .. with)
        else
            row.who:SetText(with)
        end
        local ww = all and 150 or 90 -- wider while it carries the character too
        if row.who:GetWidth() ~= ww then
            row.who:SetWidth(ww)
            row.text:SetPoint("LEFT", 80 + ww, 0)
        end
        local items = {}
        local gave, got = Side(r.gave, 0), Side(r.got, 0)
        if gave ~= L.NOTHING then items[#items + 1] = "|cffff8080>|r " .. gave end
        if got ~= L.NOTHING then items[#items + 1] = "|cff80ff80<|r " .. got end
        if r.service then items[#items + 1] = "|cff99ccff*|r " .. (r.service.enchant or r.service.mine or r.service.theirs or "") end
        if r.note then items[#items + 1] = "|cffffd100" .. r.note .. "|r" end
        row.text:SetText(table.concat(items, "  "))
        row.money:SetText(SignedMoney((r.gotMoney or 0) - (r.gaveMoney or 0)))
        row:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide(); rows[i].rec = nil end
    content:SetHeight(math.max(1, #list * ROW_H))
    empty:SetText(#list == 0 and (filter ~= "" and L.EMPTY_FILTER or L.EMPTY) or "")
    local t = Store:Totals(list)
    hist.Header(t)
    totals:SetText(L.HIST_SHOWING:format(#list))
end
ns.Refresh = Refresh

local function Place()
    frame:ClearAllPoints()
    if settings.point then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", settings.point[1], settings.point[2])
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    end
end

local function Button(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 20)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

-- Title bar of every Trader window, same order and spacing everywhere:
-- [title] ........ [extra] [theme] [gear] [x]   (all centered on the close button)
function ns:TitleBar(f, closeName)
    local close = CreateFrame("Button", closeName, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)
    local gear = CreateFrame("Button", nil, f)
    gear:SetSize(20, 20)
    gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
    gear:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    gear:SetScript("OnClick", function() ns:OpenOptions() end)
    gear:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.AH_OPTIONS_TIP)
        GameTooltip:Show()
    end)
    gear:SetScript("OnLeave", function() GameTooltip:Hide() end)
    gear:SetPoint("RIGHT", close, "LEFT", -2, 0)
    local theme = ns.Theme:Switch(f)
    theme:SetPoint("RIGHT", gear, "LEFT", -6, 0)
    return close, gear, theme
end

local function Build()
    frame = CreateFrame("Frame", "MilkshaksonTraderFrame", UIParent, "BackdropTemplate")
    frame:SetSize(W, H)
    frame:SetFrameStrata("DIALOG")   -- above other windows while open (menus, tooltips stay above)
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        frame:SetBackdropColor(0, 0, 0, 0.85)
    end
    ns.Theme:Skin(frame, "window", 220)
    frame:SetMovable(true)
    if MilkshaksonUI and MilkshaksonUI.Fit then MilkshaksonUI:Fit(frame) end
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local s = self:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local left, top = self:GetLeft(), self:GetTop()
        if left and top then settings.point = { left * s, top * s } end
        Place()
    end)
    frame:SetScript("OnShow", function() settings.shown = true; Refresh() end)
    frame:SetScript("OnHide", function() settings.shown = false end)
    tinsert(UISpecialFrames, "MilkshaksonTraderFrame")
    frame:Hide()

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText("Milkshakson - " .. L.TITLE)
    frame.title = title
    ns.Theme:Skin(title, "title")

    local _, _, theme = ns:TitleBar(frame)
    if ns.Hub then ns.Hub:Section(frame, "history", title) end   -- the Trader window's tabs + header band
    local exp = Button(frame, L.EXPORT, 80, function() ns:ShowExport() end)
    exp:SetPoint("RIGHT", theme, "LEFT", -10, 0)
    frame.exportButton = exp
    ns.Theme:Skin(frame, "tree")

    hist.BuildHeader(frame)
    search = CreateFrame("EditBox", "MilkshaksonTraderSearch", frame, "SearchBoxTemplate")
    search:SetSize(W - 28 - 150, 20)
    search:SetPoint("TOPLEFT", 16, -102)

    -- this character's trades (default) or every character's
    local all = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
    all:SetSize(22, 22)
    all:SetPoint("LEFT", search, "RIGHT", 8, 0)
    local allText = all:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    allText:SetPoint("LEFT", all, "RIGHT", 2, 0)
    allText:SetText(L.ALL_CHARS)
    all.label = allText
    all:SetScript("OnClick", function(self)
        settings.historyAll = self:GetChecked() and true or false
        Refresh()
    end)
    all:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.ALL_CHARS)
        GameTooltip:AddLine(L.ALL_CHARS_TIP, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    all:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    frame.allChars = all
    search:SetAutoFocus(false)
    if type(search.Instructions) == "table" then search.Instructions:SetText(L.SEARCH) end
    search:HookScript("OnTextChanged", function() Refresh() end)
    search:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)

    hist.BuildFilters(frame)
    scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    hist.scroll = scroll
    hist.Layout()
    scroll:SetPoint("BOTTOMRIGHT", -28, 28)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(W - 40, 1)
    scroll:SetScrollChild(content)

    empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOPLEFT", scroll, "TOPLEFT", 8, -8)
    empty:SetPoint("RIGHT", scroll, "RIGHT", -8, 0)
    empty:SetJustifyH("LEFT")

    totals = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    totals:SetPoint("BOTTOMLEFT", 10, 9)
    totals:SetPoint("RIGHT", -10, 0)
    totals:SetJustifyH("LEFT")

    Place()
end

function ns:Toggle(show)
    if show == nil then show = not frame:IsShown() end
    -- Above the Settings window when opened from Options (it is HIGH strata).
    local onTop = SettingsPanel and SettingsPanel:IsShown()
    frame:SetFrameStrata("DIALOG")
    if show then frame:Raise() end
    if show then frame:Show(); Refresh() else frame:Hide() end
end

---------------------------------------------------------------------------
-- After a trade
---------------------------------------------------------------------------
function ns.OnTrade(rec)
    if settings.chat then
        Say(L.CHAT_TRADE:format(rec.with or L.UNKNOWN, Side(rec.gave, rec.gaveMoney), Side(rec.got, rec.gotMoney)))
    end
end

---------------------------------------------------------------------------
-- Item tooltip
---------------------------------------------------------------------------
local function AddItemLines(tt, itemID)
    if not (settings and settings.tooltip and itemID) then return end
    local s = Store:ItemStats(itemID)
    if not s then return end
    tt:AddLine(" ")
    tt:AddLine(L.TIP_HEADER, 0.2, 1, 0.6)
    if s.gave > 0 then tt:AddLine(L.TIP_GAVE:format(s.gaveN, s.gave), 1, 1, 1) end
    if s.got > 0 then tt:AddLine(L.TIP_GOT:format(s.gotN, s.got), 1, 1, 1) end
    local r = s.last
    if r then
        local fmt = s.lastSide == "gave" and L.TIP_LAST_GAVE or L.TIP_LAST_GOT
        tt:AddLine(fmt:format(r.with or L.UNKNOWN, Ago(r.created)), 0.7, 0.7, 0.7)
    end
end
ns.AddItemLines = AddItemLines

local function HookTooltip()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
            if tt == GameTooltip or tt == ItemRefTooltip then
                AddItemLines(tt, data and data.id)
                if ns.Crates then pcall(ns.Crates.OnTooltip, tt, data) end   -- waylaid crate: what you have for it
            end
        end)
    elseif GameTooltip and GameTooltip.HookScript then
        GameTooltip:HookScript("OnTooltipSetItem", function(tt)
            local _, link = tt:GetItem()
            AddItemLines(tt, link and tonumber(link:match("item:(%d+)")))
        end)
    end
end

---------------------------------------------------------------------------
-- Events / slash
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... ~= ADDON then return end
        self:UnregisterEvent("ADDON_LOADED")
        Store:Init()
        settings = Store:Settings()
        ns.Theme:Init(settings)
        ns.Flip:Init(settings)
        ns:ApplyLocale(settings.locale)
        Build()
        Popups()
        HookTooltip()
        Store:OnChange(function() Refresh() end)
        for _, e in ipairs(ns.Capture.EVENTS) do pcall(self.RegisterEvent, self, e) end
        for _, e in ipairs(ns.Auction.EVENTS) do pcall(self.RegisterEvent, self, e) end
        for _, e in ipairs(ns.Flip.EVENTS) do pcall(self.RegisterEvent, self, e) end
        ns:BuildOptions(settings)
        if settings.shown then frame:Show() end
    else
        ns.Capture:OnEvent(event, ...)
        ns.Auction:OnEvent(event, ...)
        ns.Flip:OnEvent(event, ...)
    end
end)

---------------------------------------------------------------------------
-- Actions shared by slash commands and buttons
---------------------------------------------------------------------------
-- Lists per account or per character (Store:InitProfiles): switch, fill the new
-- profile's missing lists, redraw everything.
function ns:SetProfile(mode)
    Store:SetProfile(mode)
    ns.Flip:Init(settings)
    ns.Flip:Reevaluate()
    ns.Flip:RenderWatch()
    Say(mode == "char" and L.PROFILE_CHAR_ON:format(Store:CharKey()) or L.PROFILE_ACCOUNT_ON)
end

function ns:ResetPosition()
    settings.point = nil
    Place()
    Say(L.RESET)
end

function ns:Status()
    local db = Store:DB()
    Say(L.STATUS:format(#Store:List(), db.install, db.seq, db.sync.enabled and L.ON or L.OFF))
end

function ns:Probe()
    local ok, missing = ns.Capture:Probe()
    Say(L.PROBE_OK:format(#ok, table.concat(ok, ", ")))
    Say(L.PROBE_MISSING:format(#missing, #missing > 0 and table.concat(missing, ", ") or "-"))
end

function ns:ProbeAH(arg)
    ns.Auction:Probe(arg, function(p, live)
        local st = p.static
        Say(L.PROBE_AH_API:format(#st.ok, #st.ok + #st.missing, #st.events, #st.events + #st.eventsMissing,
            st.cApi and #st.cApi or 0))
        if not live then
            Say(L.PROBE_AH_CLOSED)
        else
            local n = live.commodityCount or live.itemCount or live.classicCount or 0
            local first = (live.commodityRows or live.itemRows or live.classicRows or {})[1]
            local price = type(first) == "table" and (first.unitPrice or first.buyoutAmount or first[10]) or nil
            Say(L.PROBE_AH_LIVE:format(live.itemName or live.itemID, tostring(live.search),
                tostring(live.finished), n, price and Money(price) or "-"))
        end
        Say(L.PROBE_AH_SAVED)
    end)
end

SLASH_MILKSHAKSONTRADER1 = "/tr"
SLASH_MILKSHAKSONTRADER2 = "/mtr"
SLASH_MILKSHAKSONTRADER3 = "/trader"
SLASH_MILKSHAKSONTRADER4 = "/mtrader"
SlashCmdList.MILKSHAKSONTRADER = function(msg)
    msg = strtrim((msg or ""):lower())
    if msg == "" or msg == "show" then
        ns.Hub:Toggle()          -- the Trader window, on its home tab
    elseif msg == "history" or msg == "trades" then
        ns.Hub:Open("history")
    elseif msg == "config" or msg == "options" then
        ns:OpenOptions()
    elseif msg == "export" or msg == "csv" then
        ns:ShowExport()
    elseif msg == "reset" then
        ns:ResetPosition()
    elseif msg == "clear" then
        ns:AskClear()
    elseif msg == "status" then
        ns:Status()
    elseif msg == "ah" or msg == "flip" then
        ns.Hub:Open("ah")    elseif msg:match("^watch") then
        local id = tonumber(msg:match("item:(%d+)") or msg:match("(%d+)"))
        if id then
            ns.Flip:WatchToggle(id)
        else
            ns.Flip:ToggleWatchFrame()
        end
    elseif msg:match("^probe ah") then
        ns:ProbeAH(msg:sub(9))
    elseif msg == "probe" then
        ns:Probe()
    elseif msg == "debug crates" then
        ns.Crates:ShowDebug()
    elseif msg == "crates" or msg == "caixotes" then
        ns.Crates:Toggle()
    elseif msg:match("^lang") then
        local arg = strtrim(msg:sub(5))
        local available = table.concat(ns:AvailableLocales(), ", ")
        if arg == "" or arg == "auto" then
            settings.locale = nil
            local code = ns:ApplyLocale(nil)
            Say(L.LANG_AUTO:format(ns.Locales[code]._name, code))
        else
            local code
            for c in pairs(ns.Locales) do if c:lower() == arg then code = c end end
            if code then
                settings.locale = code
                ns:ApplyLocale(code)
                Say(L.LANG_SET:format(ns.Locales[code]._name, code))
            else
                Say(L.LANG_UNKNOWN:format(arg, available))
            end
        end
        Refresh()
    else
        Say(L.HELP1)
        Say(L.HELP2)
        Say(L.HELP3:format(table.concat(ns:AvailableLocales(), ", ")))
    end
end

function MilkshaksonTrader_OnAddonCompartmentClick(_, button)
    if button == "RightButton" then ns:OpenOptions() else ns.Hub:Toggle() end
end
