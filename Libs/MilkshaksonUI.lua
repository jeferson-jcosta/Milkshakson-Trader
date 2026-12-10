-- MilkshaksonUI: tiny shared options toolkit for the Milkshakson- addons.
-- Every Milkshakson addon ships this same file; the newest version wins.
-- Creates one "Milkshakson" category under Options > AddOns, with one
-- sub-page per addon. Falls back to a standalone window if the Settings
-- API is unavailable.

local VERSION = 16
local lib = _G.MilkshaksonUI
if lib and (lib.version or 0) >= VERSION then return end
lib = lib or {}
lib.version = VERSION
_G.MilkshaksonUI = lib
lib.panels = lib.panels or {}   -- title -> panel: built again in place when the language changes (v9)

local PT = GetLocale() == "ptBR"

-- Donation info shown on every Milkshakson options page. Empty = hidden.
lib.SUPPORT = {
    paypal = "https://www.paypal.com/donate/?business=Q72ZP8CCJ6PFA&currency_code=BRL",
    pix = "2d8f2ae7-76df-497d-9afa-cb7d12dd73f9",
}

---------------------------------------------------------------------------
-- Categories
---------------------------------------------------------------------------
function lib:GetParent()
    if self.parent then return self.parent end
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return nil end
    local f = CreateFrame("Frame")
    local t = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    t:SetPoint("TOPLEFT", 16, -16)
    t:SetText("Milkshakson")
    local d = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    d:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -8)
    d:SetText(PT and "Escolha um addon na lista à esquerda." or "Pick an addon in the list on the left.")
    f.y = -70
    f.refreshers = {}
    function f:Refresh() end
    self:FairPlay(f)
    self:Support(f)
    local cat = Settings.RegisterCanvasLayoutCategory(f, "Milkshakson")
    Settings.RegisterAddOnCategory(cat)
    self.parent = cat
    return cat
end

local function Standalone(panel, name)
    local w = CreateFrame("Frame", nil, UIParent, "BasicFrameTemplateWithInset")
    w:SetSize(460, 520)
    w:SetPoint("CENTER")
    w:SetMovable(true)
    w:EnableMouse(true)
    w:RegisterForDrag("LeftButton")
    w:SetScript("OnDragStart", w.StartMoving)
    w:SetScript("OnDragStop", w.StopMovingOrSizing)
    w:SetFrameStrata("DIALOG")
    w:Hide()
    if type(w.TitleText) == "table" then w.TitleText:SetText("Milkshakson - " .. name) end
    panel:SetParent(w)
    panel:SetPoint("TOPLEFT", 4, -24)
    panel:SetPoint("BOTTOMRIGHT", -4, 4)
    return { standalone = w }
end

function lib:Register(panel, name)
    -- built again (language changed): same page, new texts
    if rawget(panel, "category") then
        panel:SetHeight(-panel.y + 24)
        panel:Refresh()
        return rawget(panel, "category")
    end
    local frame = panel.outer or panel
    if panel.Refresh then panel:Refresh() end -- checkboxes reflect saved values right away
    local parent = self:GetParent()
    if parent and Settings.RegisterCanvasLayoutSubcategory then
        local ok, sub = pcall(Settings.RegisterCanvasLayoutSubcategory, parent, frame, name)
        if ok and sub then panel.category = sub; return sub end
    end
    panel.category = Standalone(frame, name)
    return panel.category
end

function lib:Open(cat)
    if not cat then return end
    if cat.standalone then
        cat.standalone:SetShown(not cat.standalone:IsShown())
        return
    end
    if InCombatLockdown() then
        print("|cff33ff99[Milkshakson]|r " .. (PT and "as opções abrem fora de combate." or "options open out of combat."))
        return
    end
    local id = cat.GetID and cat:GetID() or cat.ID
    if not pcall(Settings.OpenToCategory, id) then pcall(Settings.OpenToCategory, cat) end
end

---------------------------------------------------------------------------
-- Widgets (simple top-down layout; p.y is the cursor)
---------------------------------------------------------------------------
local function Tooltip(frame, title, text)
    if not text then return end
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title, 1, 1, 1)
        GameTooltip:AddLine(text, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", GameTooltip_Hide)
end

function lib:NewPanel(title, desc)
    -- Same title again (the addon builds its page again after a language change):
    -- empty the page and fill it with the new texts; it stays registered.
    local old = lib.panels[title]
    if old then
        for _, c in ipairs({ old:GetChildren() }) do c:Hide(); c:ClearAllPoints() end
        for _, r in ipairs({ old:GetRegions() }) do r:Hide() end
        rawset(old, "refreshers", {})
        local t = old:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        t:SetPoint("TOPLEFT", 16, -16)
        t:SetText(title)
        local d = old:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        d:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -6)
        d:SetPoint("RIGHT", old, "RIGHT", -16, 0)
        d:SetJustifyH("LEFT")
        d:SetText(desc or "")
        old.y = -64
        lib:SupportBanner(old)
        return old
    end
    -- Outer frame is what gets registered; content scrolls inside it (mouse wheel).
    local outer = CreateFrame("Frame")
    outer:Hide() -- so OnShow fires every time the options page is opened
    local scroll = CreateFrame("ScrollFrame", nil, outer)
    scroll:SetPoint("TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT")
    scroll:EnableMouseWheel(true)
    local p = CreateFrame("Frame", nil, scroll)
    p:SetSize(600, 800)
    scroll:SetScrollChild(p)
    scroll:SetScript("OnSizeChanged", function(_, w) p:SetWidth(w) end)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local max = math.max(0, p:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.min(max, math.max(0, self:GetVerticalScroll() - delta * 40)))
    end)
    p.outer = outer
    p.refreshers = {}
    local t = p:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    t:SetPoint("TOPLEFT", 16, -16)
    t:SetText(title)
    local d = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    d:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -6)
    d:SetPoint("RIGHT", p, "RIGHT", -16, 0)
    d:SetJustifyH("LEFT")
    d:SetText(desc or "")
    p.y = -64
    lib:SupportBanner(p)
    outer:SetScript("OnShow", function() p:SetHeight(-p.y + 24); p:Refresh() end)
    -- The Settings panel also calls these on canvas pages.
    outer.OnRefresh = function() p:Refresh() end
    outer.OnCommit = function() end
    outer.OnDefault = function() end
    function p:Refresh()
        self.refreshing = true
        for _, fn in ipairs(self.refreshers) do
            local ok, err = pcall(fn)
            if not ok then geterrorhandler()(err) end
        end
        self.refreshing = false
    end
    lib.panels[title] = p
    return p
end

function lib:Section(p, text)
    p.y = p.y - 8
    local fs = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", 16, p.y)
    fs:SetText(text)
    local line = p:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 0.82, 0, 0.25)
    line:SetHeight(1)
    line:SetPoint("LEFT", fs, "RIGHT", 8, 0)
    line:SetPoint("RIGHT", p, "RIGHT", -16, 0)
    p.y = p.y - 22
end

function lib:Check(p, label, tip, get, set)
    local cb = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", 18, p.y)
    local fs = type(cb.Text) == "table" and cb.Text or nil
    if not fs then
        fs = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    end
    fs:SetFontObject(GameFontHighlight)
    fs:SetText(label)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    Tooltip(cb, label, tip)
    p.refreshers[#p.refreshers + 1] = function() cb:SetChecked(get() and true or false) end
    p.y = p.y - 28
    return cb
end

function lib:Slider(p, label, minV, maxV, step, fmt, get, set, tip)
    local fs = p:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("TOPLEFT", 22, p.y)
    fs:SetText(label)
    local val = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    val:SetPoint("LEFT", fs, "RIGHT", 8, 0)

    local s = CreateFrame("Slider", nil, p, "BackdropTemplate")
    s:SetOrientation("HORIZONTAL")
    s:SetSize(260, 17)
    s:SetPoint("TOPLEFT", 22, p.y - 18)
    s:SetBackdrop({
        bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
        edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 3, right = 3, top = 6, bottom = 6 },
    })
    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    thumb:SetSize(32, 32)
    s:SetThumbTexture(thumb)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepsOnDrag then s:SetObeyStepsOnDrag(true) end
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, delta)
        self:SetValue(math.min(maxV, math.max(minV, self:GetValue() + delta * step)))
    end)

    local lo = s:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    lo:SetPoint("TOPLEFT", s, "BOTTOMLEFT", 2, 0)
    lo:SetText(fmt:format(minV))
    local hi = s:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hi:SetPoint("TOPRIGHT", s, "BOTTOMRIGHT", -2, 0)
    hi:SetText(fmt:format(maxV))

    local function Show(v) val:SetText(fmt:format(v)) end
    s:SetScript("OnValueChanged", function(self, v)
        v = math.floor(v / step + 0.5) * step
        Show(v)
        if not p.refreshing then set(v) end
    end)
    Tooltip(s, label, tip)
    p.refreshers[#p.refreshers + 1] = function()
        local v = tonumber(get()) or minV
        Show(v)
        s:SetValue(v)
    end
    p.y = p.y - 52
    return s
end

-- One row of buttons: { {label, onClick, tooltip}, ... }; label may be a function (re-read on refresh)
function lib:Buttons(p, list)
    local x = 20
    for _, b in ipairs(list) do
        local btn = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        local function Label() return type(b[1]) == "function" and b[1]() or b[1] end
        btn:SetText(Label())
        btn:SetSize(math.max(110, btn:GetFontString():GetStringWidth() + 24), 22)
        if type(b[1]) == "function" then
            p.refreshers[#p.refreshers + 1] = function() btn:SetText(Label()) end
        end
        btn:SetPoint("TOPLEFT", x, p.y)
        btn:SetScript("OnClick", function() b[2]() p:Refresh() end)
        Tooltip(btn, Label(), b[3])
        x = x + btn:GetWidth() + 8
    end
    p.y = p.y - 30
end

-- Radio group drawn as checkboxes on one row: options = { {value, text}, ... }
function lib:Radio(p, options, get, set)
    local x, boxes = 18, {}
    for _, o in ipairs(options) do
        local cb = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
        cb:SetPoint("TOPLEFT", x, p.y - 4)
        local fs = (type(cb.text) == "table" and cb.text) or (type(cb.Text) == "table" and cb.Text)
            or cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        fs:SetFontObject(GameFontHighlight)
        fs:SetText(o[2])
        cb.value = o[1]
        cb:SetScript("OnClick", function()
            set(o[1])
            for _, b in ipairs(boxes) do b:SetChecked(b.value == o[1]) end
        end)
        boxes[#boxes + 1] = cb
        x = x + 30 + fs:GetStringWidth() + 16
    end
    p.refreshers[#p.refreshers + 1] = function()
        local cur = get()
        for _, b in ipairs(boxes) do b:SetChecked(b.value == cur) end
    end
    p.y = p.y - 30
end

function lib:Note(p, text)
    local fs = p:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    fs:SetPoint("TOPLEFT", 22, p.y)
    fs:SetPoint("RIGHT", p, "RIGHT", -16, 0)
    fs:SetJustifyH("LEFT")
    fs:SetText(text)
    p.y = p.y - 20
end

-- Language picker shared by all addons ("auto" = follow the game client).
function lib:Language(p, ns, db, onChange, label)
    local opts = { { "auto", "Auto (" .. GetLocale() .. ")" } }
    for _, code in ipairs(ns:AvailableLocales()) do
        opts[#opts + 1] = { code, ns.Locales[code]._name }
    end
    self:Radio(p, opts,
        function() return db.locale or "auto" end,
        function(v)
            db.locale = (v ~= "auto") and v or nil
            ns:ApplyLocale(db.locale)
            if onChange then onChange() end
            -- this page in the new language too (next frame: not from inside its own click)
            if ns.BuildOptions then
                local function again() pcall(ns.BuildOptions, ns, db) end
                if C_Timer and C_Timer.After then C_Timer.After(0, again) else again() end
            end
        end)
    if label then self:Note(p, label) end
end

---------------------------------------------------------------------------
-- "Buy me a coffee" section with copyable fields
---------------------------------------------------------------------------
local function CopyBox(p, label, value)
    local fs = p:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("TOPLEFT", 22, p.y)
    fs:SetText(label)
    local eb = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
    eb:SetSize(380, 20)
    eb:SetPoint("TOPLEFT", 28, p.y - 16)
    eb:SetAutoFocus(false)
    eb:SetFontObject(GameFontHighlightSmall)
    eb:SetText(value)
    eb:SetCursorPosition(0)
    eb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    eb:SetScript("OnMouseUp", function(self) self:SetFocus(); self:HighlightText() end)
    eb:SetScript("OnTextChanged", function(self, userInput)
        if userInput then self:SetText(value); self:HighlightText() end
    end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    p.y = p.y - 44
end

---------------------------------------------------------------------------
-- Performance meter (v15): time spent in an addon's own handlers, measured
-- with debugprofilestop (ms). Always on: two clock reads per call. Kept in
-- the addon's saved variables (store.perf = this session, store.perfLast =
-- the one before), so a freeze can be found after the game is closed.
-- slow = calls of 16 ms or more (a dropped frame at 60 fps).
---------------------------------------------------------------------------
local SLOW_MS = 16
function lib:Perf()
    local P = { t = {}, since = GetTime and GetTime() or 0 }
    local clock = debugprofilestop
    local function Record(name, t0, ...)
        local ms = clock() - t0
        local e = P.t[name]
        if not e then e = { n = 0, ms = 0, max = 0, slow = 0 }; P.t[name] = e end
        e.n = e.n + 1
        e.ms = e.ms + ms
        if ms > e.max then e.max = ms; e.maxAt = date and date("%H:%M:%S") or nil end
        if ms >= SLOW_MS then e.slow = e.slow + 1 end
        return ...
    end
    -- fn wrapped: same arguments and results; an error still goes to the game.
    function P:Wrap(name, fn)
        if type(clock) ~= "function" or type(fn) ~= "function" then return fn end
        return function(...)
            local t0 = clock()
            return Record(name, t0, fn(...))
        end
    end
    -- fn(...) now, timed under name (e.g. one name per event).
    function P:Run(name, fn, ...)
        if type(clock) ~= "function" then return fn(...) end
        local t0 = clock()
        return Record(name, t0, fn(...))
    end
    -- store = the addon's saved table: keeps this session's numbers there.
    function P:Attach(store)
        if type(store) ~= "table" then return end
        if type(store.perf) == "table" then store.perfLast = store.perf end
        store.perf = { since = time and time() or 0, t = P.t }
        lib.blockedStores[store] = true -- v16: blocked actions are kept here too
    end
    function P:Reset()
        wipe(P.t)
        P.since = GetTime and GetTime() or 0
    end
    -- Lines, most total time first.
    function P:Report(max)
        local list, total = {}, 0
        for name, e in pairs(P.t) do list[#list + 1] = { name, e }; total = total + e.ms end
        table.sort(list, function(a, b) return a[2].ms > b[2].ms end)
        local secs = math.max(1, (GetTime and GetTime() or 0) - P.since)
        local out = { ("%s %d min: %.0f ms (%.2f ms/s)"):format(PT and "Sessão" or "Session", math.floor(secs / 60), total, total / secs) }
        for i = 1, math.min(#list, max or 12) do
            local name, e = list[i][1], list[i][2]
            out[#out + 1] = ("%s: %d x, %.0f ms, %s %.1f ms%s%s"):format(name, e.n, e.ms, PT and "pior" or "worst", e.max,
                e.maxAt and (" (" .. e.maxAt .. ")") or "", e.slow > 0 and ((PT and ", lentas " or ", slow ") .. e.slow) or "")
        end
        return out
    end
    return P
end

---------------------------------------------------------------------------
-- v16: own dialog. The game's StaticPopup system must never be used by an
-- addon (writing StaticPopupDialogs or calling StaticPopup_Show/Hide taints
-- the game's popups: Esc then fails with "action only available to the
-- Blizzard UI" and the game offers to disable the addon).
--   UI:Dialog({ text = "...", edit = "initial" | nil, copy = true|nil,
--               accept = "OK", cancel = "Cancel" | false,
--               onAccept = function(text) end, onCancel = function() end })
-- Esc and Cancel close it; Enter = accept. One dialog at a time.
---------------------------------------------------------------------------
local function BuildDialog()
    local f = CreateFrame("Frame", "MilkshaksonUIDialog", UIParent, "BackdropTemplate")
    f:SetSize(420, 130)
    f:SetPoint("CENTER", 0, 180)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 24,
            insets = { left = 6, right = 6, top = 6, bottom = 6 } })
    end
    f.text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    f.text:SetPoint("TOP", 0, -18)
    f.text:SetWidth(380)
    f.edit = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    f.edit:SetSize(370, 22)
    f.edit:SetAutoFocus(false)
    f.ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.ok:SetSize(110, 22)
    f.no = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.no:SetSize(110, 22)
    local function Close(accepted)
        local o = f.opts
        f.opts = nil
        f:Hide()
        if not o then return end
        if accepted then
            if o.onAccept then o.onAccept(f.edit:GetText()) end
        elseif o.onCancel then
            o.onCancel()
        end
    end
    f.Close = Close
    f.ok:SetScript("OnClick", function() Close(true) end)
    f.no:SetScript("OnClick", function() Close(false) end)
    f.edit:SetScript("OnEnterPressed", function() Close(true) end)
    f.edit:SetScript("OnEscapePressed", function() Close(false) end)
    f.edit:SetScript("OnTextChanged", function(eb, user)
        local o = f.opts
        if user and o and o.copy and eb:GetText() ~= o.edit then eb:SetText(o.edit or ""); eb:HighlightText() end
    end)
    f:SetScript("OnHide", function() if f.opts then Close(false) end end)
    f:Hide()
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "MilkshaksonUIDialog") end -- Esc closes it (our frame, by name)
    return f
end

function lib:Dialog(o)
    if type(o) ~= "table" then return end
    local f = self.dialog or BuildDialog()
    self.dialog = f
    if f:IsShown() then f.opts = nil; f:Hide() end
    f.opts = o
    f.text:SetText(o.text or "")
    local sh = tonumber(f.text:GetStringHeight()) or 14
    local h = 44 + sh
    local hasEdit = o.edit ~= nil
    f.edit:SetShown(hasEdit)
    if hasEdit then
        f.edit:ClearAllPoints()
        f.edit:SetPoint("TOP", f.text, "BOTTOM", 0, -10)
        f.edit:SetText(o.edit or "")
        h = h + 32
    end
    f.ok:SetText(o.accept or OKAY or "OK")
    f.ok:ClearAllPoints()
    f.no:ClearAllPoints()
    if o.cancel == false then
        f.no:Hide()
        f.ok:SetPoint("BOTTOM", 0, 16)
    else
        f.no:Show()
        f.no:SetText(o.cancel or CANCEL or "Cancel")
        f.ok:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -4, 16)
        f.no:SetPoint("BOTTOMLEFT", f, "BOTTOM", 4, 16)
    end
    f:SetHeight(h + 30)
    f:Show()
    f:Raise()
    if hasEdit then
        f.edit:SetFocus()
        f.edit:HighlightText()
    end
    return f
end

-- v16: shift-click link into the chat box being typed in. Only the edit box's
-- own method is called (never the game's chat Lua, which an addon taints).
function lib:InsertLink(link)
    if not link then return false end
    local get = (ChatFrameUtil and ChatFrameUtil.GetActiveWindow) or ChatEdit_GetActiveWindow
    local eb = get and get()
    if eb and eb.Insert then eb:Insert(link); return true end
    return false
end

-- v16: big warning text in the middle of the screen, on our own frame (the
-- game's RaidWarningFrame / RaidNotice_AddMessage are Blizzard code).
function lib:Notice(text, r, g, b)
    local f = self.noticeFrame
    if not f then
        f = CreateFrame("Frame", nil, UIParent)
        f:SetSize(800, 40)
        f:SetPoint("TOP", UIParent, "TOP", 0, -180)
        f:SetFrameStrata("HIGH")
        f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
        f.text:SetAllPoints()
        f:SetScript("OnUpdate", function(fr, el)
            fr.left = fr.left - el
            if fr.left <= 0 then fr:Hide() elseif fr.left < 1 then fr:SetAlpha(fr.left) end
        end)
        f:Hide()
        self.noticeFrame = f
    end
    f.text:SetText(text or "")
    f.text:SetTextColor(r or 1, g or 0.3, b or 0.1)
    f.left = 5
    f:SetAlpha(1)
    f:Show()
end

---------------------------------------------------------------------------
-- "Buy me a coffee" banner at the top of every Milkshakson options page.
-- Addons can't open a browser: the buttons show the link selected in a
-- dialog, ready for Ctrl+C.
---------------------------------------------------------------------------
function lib:CopyLink(title, value)
    self:Dialog({
        text = title .. "\n" .. (PT and "Ctrl+C para copiar, depois cole no navegador ou no app do banco."
            or "Ctrl+C to copy, then paste it in your browser or bank app."),
        edit = value or "", copy = true, cancel = false,
    })
end

---------------------------------------------------------------------------
-- v16: blocked-action watch. If the game ever blocks a call from one of our
-- addons (ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN), say which function
-- in the chat and keep it in the addon's saved table (store.blocked, through
-- Perf():Attach), so the exact cause is known and fixed.
---------------------------------------------------------------------------
lib.blockedStores = lib.blockedStores or {}
function lib:WatchBlocked()
-- store = the addon's saved table: blocked actions are kept in store.blocked.
function lib:KeepBlocked(store) if type(store) == "table" then lib.blockedStores[store] = true end end
    if self.blockedEv then return end
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("ADDON_ACTION_BLOCKED")
    ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
    ev:SetScript("OnEvent", function(_, event, addon, func)
        if type(addon) ~= "string" or not addon:find("^Milkshakson%-") then return end
        local e = { addon = addon, func = tostring(func or "?"), event = event,
            at = date and date("%Y-%m-%d %H:%M:%S") or "", zone = GetRealZoneText and GetRealZoneText() or "",
            combat = InCombatLockdown and InCombatLockdown() or false }
        for store in pairs(lib.blockedStores) do
            store.blocked = store.blocked or {}
            if #store.blocked >= 20 then table.remove(store.blocked, 1) end
            store.blocked[#store.blocked + 1] = e
        end
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(("|cffff4040[Milkshakson]|r %s: %s %s (%s). %s"):format(addon,
                PT and "o jogo bloqueou" or "the game blocked", e.func, event,
                PT and "Avise o autor, por favor." or "Please report it to the author."))
        end
    end)
    self.blockedEv = ev
end
lib:WatchBlocked()

function lib:SupportBanner(p)
    local S = self.SUPPORT or {}
    if (S.paypal or "") == "" and (S.pix or "") == "" then return end
    local box = CreateFrame("Frame", nil, p, "BackdropTemplate")
    box:SetPoint("TOPLEFT", 16, p.y)
    box:SetPoint("RIGHT", p, "RIGHT", -16, 0)
    box:SetHeight(50)
    if box.SetBackdrop then
        box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        box:SetBackdropColor(0.35, 0.2, 0.05, 0.6)
        box:SetBackdropBorderColor(1, 0.82, 0, 0.9)
    end
    local icon = box:CreateTexture(nil, "ARTWORK")
    icon:SetSize(32, 32)
    icon:SetPoint("LEFT", 9, 0)
    icon:SetTexture("Interface\\Icons\\INV_Drink_04")
    local t = box:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    t:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -1)
    t:SetText(PT and "Gostou? Me pague um café" or "Enjoying it? Buy me a coffee")
    local sub = box:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -3)
    sub:SetText(PT and "Clique para copiar o link" or "Click to copy the link")
    local x = -10
    for _, b in ipairs({ { "pix", PT and "PIX (Brasil)" or "PIX (Brazil)" }, { "paypal", "PayPal" } }) do
        local value = S[b[1]]
        if (value or "") ~= "" then
            local btn = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
            btn:SetText(b[2])
            btn:SetSize(100, 24)
            btn:SetPoint("RIGHT", box, "RIGHT", x, 0)
            btn:SetScript("OnClick", function() lib:CopyLink(b[2], value) end)
            Tooltip(btn, b[2], value)
            x = x - 106
        end
    end
    p.y = p.y - 60
    p.supportShown = true
end

---------------------------------------------------------------------------
-- v12: fair play notice on every Milkshakson options page (user rule: no
-- addon breaks the game's rules or fair play, and every one tells the player).
--   UI:FairPlay(panel, ns.localeCode)   -- in the addon's language
---------------------------------------------------------------------------
lib.FAIR_PLAY = {
    en = { "Fair play",
        "This addon follows the game's rules: it only shows what the game already tells you, and every action needs your own click. No automation, no unfair advantage: play fair and respect the other players." },
    pt = { "Jogo limpo",
        "Este addon segue as regras do jogo: só mostra o que o próprio jogo já informa, e toda ação precisa do seu clique. Sem automação, sem vantagem injusta: jogue limpo e respeite os outros jogadores." },
}

function lib:FairPlay(p, lang)
    local pt = (lang or (PT and "ptBR" or "enUS")) == "ptBR"
    local txt = pt and self.FAIR_PLAY.pt or self.FAIR_PLAY.en
    local box = CreateFrame("Frame", nil, p, "BackdropTemplate")
    box:SetPoint("TOPLEFT", 16, p.y)
    box:SetPoint("RIGHT", p, "RIGHT", -16, 0)
    box:SetHeight(58)
    if box.SetBackdrop then
        box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        box:SetBackdropColor(0.05, 0.15, 0.3, 0.6)
        box:SetBackdropBorderColor(0.4, 0.7, 1, 0.9)
    end
    local icon = box:CreateTexture(nil, "ARTWORK")
    icon:SetSize(32, 32)
    icon:SetPoint("LEFT", 9, 0)
    icon:SetTexture("Interface\\Icons\\INV_Shield_06")
    local t = box:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    t:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 4)
    t:SetText(txt[1])
    local body = box:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    body:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -3)
    body:SetPoint("RIGHT", box, "RIGHT", -10, 0)
    body:SetJustifyH("LEFT")
    body:SetText(txt[2])
    p.y = p.y - 68
    return box
end

function lib:Support(p)
    if p.supportShown then return end -- already at the top (SupportBanner)
    local S = self.SUPPORT or {}
    if (S.paypal or "") == "" and (S.pix or "") == "" then return end
    self:Section(p, PT and "Apoie com um café" or "Buy me a coffee")
    self:Note(p, PT and "Gostou dos addons? Clique no campo, Ctrl+C para copiar e cole no navegador ou no app do banco."
        or "Enjoying the addons? Click a field, press Ctrl+C to copy, then paste it in your browser or bank app.")
    if (S.paypal or "") ~= "" then CopyBox(p, "PayPal", S.paypal) end
    if (S.pix or "") ~= "" then CopyBox(p, PT and "PIX (Brasil)" or "PIX (Brazil)", S.pix) end
end

---------------------------------------------------------------------------
-- What's new (v10): after an update, a popup with the release notes of the
-- versions since the one last seen. One popup at a time (queued across the
-- Milkshakson addons), a few seconds after login and never in combat.
--   lib:WhatsNew{ title = "Ready Quests", version = "2.13.0", notes = ns.NOTES,
--                 db = savedVars, lang = "ptBR", force = true (options button) }
--   notes = { { v = "2.13.0", en = { "line", ... }, pt = { ... } }, ... } newest first
--   v13: addon = folder name (icon from its .toc IconTexture) or icon = path,
--        accent = { r, g, b } (the addon's theme accent; default = faction)
-- db.seenVersion = last version shown; db.whatsNew == false = don't show on updates.
---------------------------------------------------------------------------
local function VerNum(v)
    local a, b, c = tostring(v or ""):match("(%d+)%.?(%d*)%.?(%d*)")
    return (tonumber(a) or 0) * 1000000 + (tonumber(b) or 0) * 1000 + (tonumber(c) or 0)
end
lib.VerNum = VerNum

local function Markup(line)
    line = line:gsub("%*%*(.-)%*%*", "|cffffd100%1|r")
    line = line:gsub("`(.-)`", "|cff99ccff%1|r")
    return line
end

-- v13: the notes as blocks, drawn with their own look (mini markdown):
--   "# x" heading · "> x" quote (accent bar) · "---" divider · other lines = bullets
--   (About: the first line is the lead) · **bold** gold · `code` blue
-- k = "version" | "head" | "quote" | "rule" | "lead" | "bullet"
function lib:WhatsNewBlocks(o)
    local pt = (o.lang or (PT and "ptBR" or "enUS")) == "ptBR"
    local out = {}
    local function Line(l, lead)
        if l == "---" then out[#out + 1] = { k = "rule" }
        elseif l:sub(1, 2) == "# " then out[#out + 1] = { k = "head", t = Markup(l:sub(3)) }
        elseif l:sub(1, 2) == "> " then out[#out + 1] = { k = "quote", t = Markup(l:sub(3)) }
        elseif lead then out[#out + 1] = { k = "lead", t = Markup(l) }
        else out[#out + 1] = { k = "bullet", t = Markup(l) } end
    end
    -- v11: About pages: o.about = { en = { lines }, pt = { lines } }
    if o.about then
        for i, l in ipairs((pt and o.about.pt) or o.about.en or {}) do Line(l, i == 1) end
        return out
    end
    local from = (not o.force) and o.db and o.db.seenVersion and VerNum(o.db.seenVersion) or nil
    for _, n in ipairs(o.notes or {}) do
        local nv = VerNum(n.v)
        if nv <= VerNum(o.version) and (not from or nv > from) then
            out[#out + 1] = { k = "version", t = n.v }
            for _, l in ipairs((pt and n.pt) or n.en or {}) do Line(l, false) end
        end
        if not from and not o.force and #out > 0 then break end   -- first time: only the current version
    end
    return out
end

-- the same as plain text (kept for screen readers / tests / old callers)
function lib:WhatsNewText(o, blocks)
    local out = {}
    for _, b in ipairs(blocks or self:WhatsNewBlocks(o)) do
        if b.k == "version" or b.k == "head" then
            if #out > 0 then out[#out + 1] = " " end
            out[#out + 1] = "|cffffd100" .. b.t .. "|r"
        elseif b.k == "quote" then out[#out + 1] = "|cffffe8a0" .. b.t .. "|r"
        elseif b.k == "rule" then out[#out + 1] = " "
        elseif b.k == "lead" then out[#out + 1] = b.t
        else out[#out + 1] = "|cffbbbbbb-|r " .. b.t end
    end
    return table.concat(out, "\n")
end

-- v13 look: a header band in the addon's theme color with its icon, big name and
-- "What's new · v1.2.3"; below, each version as a card title with a line, then
-- headings, quotes (accent bar) and bullets (accent dots).
local BODY_W = 440
local FACTION_ACCENT = { alliance = { 0.4, 0.65, 1 }, horde = { 1, 0.35, 0.2 } }

local function Accent(o)
    if type(o.accent) == "table" and o.accent[1] then return o.accent end
    local fac = UnitFactionGroup and UnitFactionGroup("player")
    return fac == "Horde" and FACTION_ACCENT.horde or FACTION_ACCENT.alliance
end

local function AddonIcon(o)
    if o.icon then return o.icon end
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ic = o.addon and get and get(o.addon, "IconTexture")
    return type(ic) == "string" and ic ~= "" and ic or "Interface\\Icons\\INV_Misc_Note_01"
end

local function Height(fs)
    local h = tonumber(fs:GetStringHeight())
    return (h and h > 0) and h or 14
end

local function PoolFS(f, font, r, g, b)
    f.nfs = f.nfs + 1
    local fs = f.fsPool[f.nfs]
    if not fs then
        fs = f.child:CreateFontString(nil, "ARTWORK")
        fs:SetJustifyH("LEFT")
        f.fsPool[f.nfs] = fs
    end
    fs:SetFontObject(font)
    fs:SetTextColor(r, g, b)
    fs:SetSpacing(2)
    fs:ClearAllPoints()
    fs:Show()
    return fs
end

local function PoolTex(f, r, g, b, a)
    f.ntx = f.ntx + 1
    local t = f.txPool[f.ntx]
    if not t then t = f.child:CreateTexture(nil, "ARTWORK"); f.txPool[f.ntx] = t end
    t:SetColorTexture(r, g, b, a)
    t:ClearAllPoints()
    t:Show()
    return t
end

local function RenderBlocks(f, blocks, ac, pt)
    for _, fs in ipairs(f.fsPool) do fs:Hide() end
    for _, t in ipairs(f.txPool) do t:Hide() end
    f.nfs, f.ntx = 0, 0
    local y, ar, ag, ab = 0, ac[1], ac[2], ac[3]
    for i, b in ipairs(blocks) do
        if b.k == "version" then
            if i > 1 then y = y - 16 end
            local fs = PoolFS(f, "GameFontNormalLarge", ar, ag, ab)
            fs:SetPoint("TOPLEFT", 0, y)
            fs:SetWidth(BODY_W)
            fs:SetText((pt and "Versão " or "Version ") .. b.t)
            y = y - Height(fs) - 4
            local line = PoolTex(f, ar, ag, ab, 0.55)
            line:SetPoint("TOPLEFT", 0, y)
            line:SetSize(BODY_W, 1)
            y = y - 10
        elseif b.k == "head" then
            if i > 1 then y = y - 8 end
            local fs = PoolFS(f, "GameFontNormalLarge", 1, 0.82, 0)
            fs:SetPoint("TOPLEFT", 0, y)
            fs:SetWidth(BODY_W)
            fs:SetText(b.t)
            y = y - Height(fs) - 6
        elseif b.k == "quote" then
            local fs = PoolFS(f, "GameFontHighlightMedium", 1, 0.91, 0.63)
            fs:SetPoint("TOPLEFT", 14, y - 3)
            fs:SetWidth(BODY_W - 14)
            fs:SetText(b.t)
            local h = Height(fs) + 6
            local bg = PoolTex(f, ar, ag, ab, 0.10)
            bg:SetPoint("TOPLEFT", 0, y)
            bg:SetSize(BODY_W, h)
            local bar = PoolTex(f, ar, ag, ab, 0.9)
            bar:SetPoint("TOPLEFT", 0, y)
            bar:SetSize(3, h)
            y = y - h - 10
        elseif b.k == "rule" then
            local line = PoolTex(f, 1, 1, 1, 0.15)
            line:SetPoint("TOPLEFT", 0, y - 4)
            line:SetSize(BODY_W, 1)
            y = y - 12
        elseif b.k == "lead" then
            local fs = PoolFS(f, "GameFontHighlightMedium", 1, 1, 1)
            fs:SetPoint("TOPLEFT", 0, y)
            fs:SetWidth(BODY_W)
            fs:SetText(b.t)
            y = y - Height(fs) - 10
        else
            local dot = PoolTex(f, ar, ag, ab, 1)
            dot:SetPoint("TOPLEFT", 3, y - 5)
            dot:SetSize(5, 5)
            local fs = PoolFS(f, "GameFontHighlight", 0.86, 0.86, 0.86)
            fs:SetPoint("TOPLEFT", 16, y)
            fs:SetWidth(BODY_W - 16)
            fs:SetText(b.t)
            y = y - Height(fs) - 7
        end
    end
    return -y + 6
end

local function BuildWhatsNew()
    local f = CreateFrame("Frame", "MilkshaksonWhatsNew", UIParent, "BackdropTemplate")
    f:SetSize(500, 470)
    f:SetPoint("CENTER", 0, 60)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        f:SetBackdropColor(0.04, 0.04, 0.06, 0.96)
        f:SetBackdropBorderColor(1, 0.82, 0, 0.9)
    end
    -- header band: theme color fading to the right, icon, name, "What's new · v"
    f.band = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.band:SetPoint("TOPLEFT", 4, -4)
    f.band:SetPoint("TOPRIGHT", -4, -4)
    f.band:SetHeight(66)
    f.bandLine = f:CreateTexture(nil, "ARTWORK")
    f.bandLine:SetPoint("TOPLEFT", f.band, "BOTTOMLEFT")
    f.bandLine:SetPoint("TOPRIGHT", f.band, "BOTTOMRIGHT")
    f.bandLine:SetHeight(2)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(46, 46)
    f.icon:SetPoint("TOPLEFT", 16, -14)
    f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    f.title = f:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
    f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 12, -2)
    f.title:SetPoint("RIGHT", -36, 0)
    f.title:SetJustifyH("LEFT")
    f.title:SetTextColor(1, 1, 1)
    f.sub = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -5)
    f.sub:SetJustifyH("LEFT")
    local x = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    x:SetPoint("TOPRIGHT", -2, -2)
    x:SetScript("OnClick", function() lib:CloseWhatsNew() end)
    local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 20, -86)
    sf:SetPoint("BOTTOMRIGHT", -36, 50)
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(BODY_W, 10)
    sf:SetScrollChild(child)
    -- the whole text in one hidden string (old callers / tests); the page is drawn in blocks
    f.body = child:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    f.body:Hide()
    f.fsPool, f.txPool, f.nfs, f.ntx = {}, {}, 0, 0
    f.child, f.scroll = child, sf
    f.foot = f:CreateTexture(nil, "ARTWORK")
    f.foot:SetPoint("BOTTOMLEFT", 4, 44)
    f.foot:SetPoint("BOTTOMRIGHT", -4, 44)
    f.foot:SetHeight(1)
    local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("BOTTOMLEFT", 12, 12)
    f.cbText = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.cbText:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cb:SetScript("OnClick", function(self)
        local o = f.current
        if o and o.db then o.db.whatsNew = self:GetChecked() and true or false end
    end)
    f.cb = cb
    local ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ok:SetSize(90, 24)
    ok:SetPoint("BOTTOMRIGHT", -14, 12)
    ok:SetText(OKAY or "OK")
    ok:SetScript("OnClick", function() lib:CloseWhatsNew() end)
    f:Hide()
    lib:Fit(f)
    return f
end

---------------------------------------------------------------------------
-- v14: windows fit the monitor. Bigger than the screen -> a resizable window
-- gets smaller (not under its minimum), then any window is scaled down; kept
-- inside the screen. Again when shown and when the resolution / UI scale changes.
---------------------------------------------------------------------------
lib.fitFrames = lib.fitFrames or {}

local function FitNow(f)
    if not (f and UIParent) then return end
    local sw, sh = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
    local w, h = f:GetWidth() or 0, f:GetHeight() or 0
    if sw <= 0 or sh <= 0 or w <= 0 or h <= 0 then return end
    local m = lib.fitFrames[f] or 16
    if f.IsResizable and f:IsResizable() then
        local minW, minH = 0, 0
        if f.GetResizeBounds then minW, minH = f:GetResizeBounds() end
        local nw = math.max(math.min(w, sw - m), tonumber(minW) or 0)
        local nh = math.max(math.min(h, sh - m), tonumber(minH) or 0)
        if nw < w or nh < h then f:SetSize(nw, nh); w, h = nw, nh end
    end
    local s = math.min(1, (sw - m) / w, (sh - m) / h)
    local cur = f.GetScale and f:GetScale() or 1
    if f.SetScale and math.abs((tonumber(cur) or 1) - s) > 0.01 then f:SetScale(s) end
    if f.SetClampedToScreen then f:SetClampedToScreen(true) end
end

function lib:FitNow(f) FitNow(f) end

function lib:Fit(f, margin)
    if not f or self.fitFrames[f] then return end
    self.fitFrames[f] = margin or 16
    if f.HookScript then
        f:HookScript("OnShow", FitNow)
        -- windows that grow with their content (not by the user's drag)
        f:HookScript("OnSizeChanged", function(fr) if not (fr.IsResizable and fr:IsResizable()) then FitNow(fr) end end)
    end
    if not self.fitEv and CreateFrame then
        local ev = CreateFrame("Frame")
        for _, e in ipairs({ "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED" }) do pcall(ev.RegisterEvent, ev, e) end
        ev:SetScript("OnEvent", function(_, e)
            if e ~= "DISPLAY_SIZE_CHANGED" and e ~= "UI_SCALE_CHANGED" then return end
            local function All() for fr in pairs(lib.fitFrames) do if fr:IsShown() then FitNow(fr) end end end
            if C_Timer and C_Timer.After then C_Timer.After(0, All) else All() end
        end)
        self.fitEv = ev
    end
    if f.IsShown and f:IsShown() then FitNow(f) end
end

function lib:CloseWhatsNew()
    local f = self.wnFrame
    if f then f:Hide(); f.current = nil end
    self:NextWhatsNew()
end

function lib:NextWhatsNew()
    local q = self.wnQueue
    if not q or #q == 0 or (self.wnFrame and self.wnFrame:IsShown()) then return end
    if InCombatLockdown and InCombatLockdown() then
        if not self.wnWait then
            self.wnWait = CreateFrame("Frame")
            self.wnWait:SetScript("OnEvent", function(w) w:UnregisterAllEvents(); lib:NextWhatsNew() end)
        end
        self.wnWait:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    local o = table.remove(q, 1)
    local blocks = self:WhatsNewBlocks(o)
    local text = self:WhatsNewText(o, blocks)
    if o.db and not o.force then o.db.seenVersion = o.version end
    if text == "" then return self:NextWhatsNew() end
    local f = self.wnFrame or BuildWhatsNew()
    self.wnFrame = f
    local pt = (o.lang or (PT and "ptBR" or "enUS")) == "ptBR"
    f.current = o
    local ac = Accent(o)
    local ar, ag, ab = ac[1], ac[2], ac[3]
    f.title:SetText(o.title or "")
    f.sub:SetText(("%s  ·  v%s"):format(o.about and (pt and "Sobre" or "About") or (pt and "Novidades" or "What's new"), o.version or ""))
    f.sub:SetTextColor(ar, ag, ab)
    f.icon:SetTexture(AddonIcon(o))
    f.band:SetColorTexture(1, 1, 1, 1)
    if not (CreateColor and pcall(f.band.SetGradient, f.band, "HORIZONTAL",
            CreateColor(ar, ag, ab, 0.45), CreateColor(ar, ag, ab, 0.04))) then
        f.band:SetColorTexture(ar, ag, ab, 0.25)
    end
    f.bandLine:SetColorTexture(ar, ag, ab, 0.9)
    f.foot:SetColorTexture(ar, ag, ab, 0.35)
    if f.SetBackdropBorderColor then f:SetBackdropBorderColor(ar, ag, ab, 0.95) end
    f.body:SetText(text)
    f.child:SetHeight(RenderBlocks(f, blocks, ac, pt))
    if f.scroll.SetVerticalScroll then f.scroll:SetVerticalScroll(0) end
    f.cbText:SetText(pt and "Mostrar as novidades quando o addon atualizar" or "Show what's new when the addon updates")
    f.cb:SetShown(o.db ~= nil and not o.about)
    f.cbText:SetShown(o.db ~= nil and not o.about)
    f.cb:SetChecked(not (o.db and o.db.whatsNew == false))
    f:Show()
    if f.Raise then f:Raise() end
end

function lib:WhatsNew(o)
    if not o or not o.version then return end
    if not o.force then
        local db = o.db
        if not db or db.whatsNew == false or db.seenVersion == o.version then return end
        if db.seenVersion and VerNum(db.seenVersion) > VerNum(o.version) then db.seenVersion = o.version; return end
    end
    self.wnQueue = self.wnQueue or {}
    for _, e in ipairs(self.wnQueue) do if e.title == o.title and not e.about == not o.about then return end end
    table.insert(self.wnQueue, o)
    if o.force or not (C_Timer and C_Timer.After) then
        self:NextWhatsNew()
    else
        C_Timer.After(4, function() lib:NextWhatsNew() end)
    end
end

-- v11: the addon's description in the same window (Options > About)
function lib:About(o)
    o.about = o.about or o.notes
    o.force = true
    return self:WhatsNew(o)
end
