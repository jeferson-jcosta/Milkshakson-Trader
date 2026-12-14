-- The Trader window: three sections shown as one window with tabs under it,
-- by subject (like the game's own windows: Character / Reputation...):
--   Trades   - trade history                     (Trader.lua, MilkshaksonTraderFrame)
--   Auctions - buy & resell at the Auction House (Flip.lua,   MilkshaksonTraderAH)
--   Crates   - waylaid crates                    (Crates.lua, MilkshaksonTraderCrates)
-- One is shown at a time; a tab opens its section where the window is (the
-- Auctions section stays docked beside the Auction House while it is open).
-- Each section has a header band in the theme's colours with its icon and title.
-- /tr and the minimap icon open the home tab (settings.homeTab, Options).
local _, ns = ...
local L = ns.L
local H = {}
ns.Hub = H

H.ORDER = { "history", "ah", "crates" }
local ICON = {
    history = "Interface\\Icons\\INV_Misc_Note_02",
    ah = "Interface\\Icons\\INV_Misc_Coin_02",
    crates = "Interface\\Icons\\INV_Crate_01",
}
local LABEL = { history = "HUB_TAB_HISTORY", ah = "HUB_TAB_AH", crates = "HUB_TAB_CRATES" }

local sections = {}      -- key -> frame (once built)
local lastAt             -- { left, top } of the last section shown

local function S()
    local St = ns.Store
    if not (St and St.DB and St:DB()) then return nil end
    return St:Settings()
end

-- where the Trader window is (for a section opened from another one)
function H:At() return lastAt end

local function Remember(f)
    if f and f.GetLeft and f:GetLeft() and f:GetTop() then lastAt = { f:GetLeft(), f:GetTop() } end
end

-- the header band behind a section's title row: theme colour, its icon, a bigger title
local function Header(f, key, title)
    local band = f:CreateTexture(nil, "BORDER")
    band:SetPoint("TOPLEFT", 4, -4)
    band:SetPoint("TOPRIGHT", -4, -4)
    band:SetHeight(24)
    if ns.Theme then ns.Theme:Skin(band, "accent", 0.18) end
    local edge = f:CreateTexture(nil, "ARTWORK")
    edge:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, 0)
    edge:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT", 0, 0)
    edge:SetHeight(1)
    if ns.Theme then ns.Theme:Skin(edge, "accent", 0.6) end
    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", band, "LEFT", 4, 0)
    icon:SetTexture(ICON[key])
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    if title then
        title:ClearAllPoints()
        title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
        if title.SetFontObject and GameFontNormalLarge then title:SetFontObject(GameFontNormalLarge) end
    end
    f.hubBand, f.hubIcon = band, icon
end

-- the tabs under a section (the game's bottom tab template; plain buttons if missing)
local function Tabs(f, key)
    local tabs, prev = {}, nil
    for _, k in ipairs(H.ORDER) do
        local name = "MilkshaksonTraderTab_" .. key .. "_" .. k
        local tpl = PanelTemplates_SelectTab and C_XMLUtil and C_XMLUtil.GetTemplateInfo
            and C_XMLUtil.GetTemplateInfo("PanelTabButtonTemplate")
        local b = tpl and CreateFrame("Button", name, f, "PanelTabButtonTemplate")
        local real = b and rawget(b, "LeftActive") ~= nil
        if not real then
            b = b or CreateFrame("Button", name, f, "UIPanelButtonTemplate")
            b:SetSize(150, 24)
        else
            b.real = true
        end
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0)
        else b:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 10, real and 2 or -2) end
        b:SetText(L[LABEL[k]])
        if real and PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 0, 150) end
        b:SetScript("OnClick", function() H:Open(k) end)
        tabs[k] = b
        prev = b
    end
    f.hubTabs = tabs
end

local function Mark(f, key)
    for k, b in pairs(f.hubTabs or {}) do
        local on = k == key
        if rawget(b, "real") then
            pcall(on and PanelTemplates_SelectTab or PanelTemplates_DeselectTab, b)
        else
            if on then b:LockHighlight() else b:UnlockHighlight() end
            b:SetAlpha(on and 1 or 0.65)
        end
    end
end

-- a section frame joins the window: header band + tabs (called when it is built)
function H:Section(f, key, title)
    if not f or sections[key] == f then return end
    sections[key] = f
    Header(f, key, title)
    Tabs(f, key)
    Mark(f, key)
    if f.HookScript then
        f:HookScript("OnShow", function() Mark(f, key); if f.Raise then f:Raise() end; local s = S(); if s then s.lastTab = key end end)
        f:HookScript("OnHide", function() Remember(f) end)
    end
end

local function Build(key)
    if key == "history" then return _G.MilkshaksonTraderFrame end
    if key == "ah" then
        if not (ns.Flip:Panel()) then ns.Flip:Toggle(false) end
        return ns.Flip:Panel()
    end
    if key == "crates" then return ns.Crates:Frame() end
end

local function Show(key)
    if key == "history" then ns:Toggle(true)
    elseif key == "ah" then ns.Flip:Toggle(true)
    elseif key == "crates" then ns.Crates:Show() end
end

-- the section shown now (other than `except`)
local function Current(except)
    for _, k in ipairs(H.ORDER) do
        local f = sections[k]
        if k ~= except and f and f:IsVisible() then return f, k end
    end
end

-- open a section; the one shown before closes and the new one takes its place
function H:Open(key)
    key = key or H:Home()
    local cur = Current(key)
    if cur then Remember(cur) end
    local f = Build(key)
    local docked = key == "ah" and AuctionHouseFrame and AuctionHouseFrame:IsShown()
    if cur then cur:Hide() end
    if f and lastAt and not docked and cur then
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", lastAt[1], lastAt[2])
        local s = S()
        if key == "history" and s then s.point = { lastAt[1], lastAt[2] } end
    end
    Show(key)
    if f then Mark(f, key) end
end

-- /tr, the minimap icon: the home tab; again = close
function H:Toggle()
    local cur = Current()
    if cur then cur:Hide(); return end
    H:Open(H:Home())
end

function H:Home()
    local s = S()
    local h = s and s.homeTab
    for _, k in ipairs(H.ORDER) do if k == h then return h end end
    return "history"
end
