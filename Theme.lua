-- Theme: Alliance (blue) or Horde (red) colors for the Trader windows.
-- settings.theme = "auto" (the character's faction), "alliance" or "horde".
-- Windows register what to paint with Theme:Skin(); Theme:Apply() repaints all.
local _, ns = ...
local T = {}
ns.Theme = T

T.THEMES = {
    alliance = {
        -- near-black background (a touch of blue): the strong blue is for the
        -- border, title, tabs and buttons, so they stand out
        bg = { 0.05, 0.06, 0.09, 0.94 }, border = { 0.35, 0.55, 1, 1 },
        title = { 0.6, 0.8, 1 }, accent = { 0.4, 0.65, 1 }, list = { 0.025, 0.03, 0.045, 0.9 },
        crest = "Interface\\Timer\\Alliance-Logo",
        -- flat blue buttons in place of the game's red art: bottom / top of the
        -- gradient, border; pressed and disabled are derived
        -- Alliance banner blue: deep and strong (#1A4BB5 top -> #0A2466 bottom), gold edge
        button = { bottom = { 0.04, 0.14, 0.40 }, top = { 0.10, 0.29, 0.71 }, edge = { 0.95, 0.78, 0.3 } },
    },
    horde = {
        bg = { 0.08, 0.05, 0.05, 0.94 }, border = { 0.9, 0.25, 0.15, 1 },
        title = { 1, 0.45, 0.3 }, accent = { 1, 0.35, 0.2 }, list = { 0.045, 0.03, 0.03, 0.9 },
        crest = "Interface\\Timer\\Horde-Logo",
    },
}

local settings
local skinned = {}   -- { obj, kind, alpha }

function T:Init(s)
    settings = s
    if settings.theme == nil then settings.theme = "auto" end
end

function T:Key()
    local c = settings and settings.theme or "auto"
    if c == "alliance" or c == "horde" then return c end
    local f = UnitFactionGroup and UnitFactionGroup("player")
    return f == "Horde" and "horde" or "alliance"   -- (neutral: Alliance colors)
end

function T:Get() return T.THEMES[T:Key()] end

-- A game button (UIPanelButtonTemplate) in the theme: its red art hidden and a
-- flat gradient + border drawn instead (Alliance), or the original art (Horde).
local function Fill(c)
    local th = T:Get()
    local bt = th.button
    local f, e = rawget(c, "themeFill"), rawget(c, "themeEdge")
    if not (f and e) then return end
    if not bt then f:Hide(); e:Hide(); return end
    f:Show(); e:Show()
    local k = 1
    if c.IsEnabled and not c:IsEnabled() then
        f:SetColorTexture(0.25, 0.27, 0.32, 1)
        e:SetColorTexture(0.4, 0.42, 0.48, 1)
        return
    end
    if rawget(c, "themeDown") then k = 0.7 end
    local lo, hi = bt.bottom, bt.top
    f:SetColorTexture(1, 1, 1, 1)
    local ok = f.SetGradient and CreateColor and pcall(f.SetGradient, f, "VERTICAL",
        CreateColor(lo[1] * k, lo[2] * k, lo[3] * k, 1), CreateColor(hi[1] * k, hi[2] * k, hi[3] * k, 1))
    if not ok then f:SetColorTexture(hi[1] * k, hi[2] * k, hi[3] * k, 1) end
    e:SetColorTexture(bt.edge[1], bt.edge[2], bt.edge[3], 1)
end

function T:SkinButton(c, th)
    th = th or T:Get()
    if not rawget(c, "themeFill") then
        c.themeEdge = c:CreateTexture(nil, "BACKGROUND", nil, 6)
        c.themeEdge:SetPoint("TOPLEFT", 1, -1)
        c.themeEdge:SetPoint("BOTTOMRIGHT", -1, 1)
        c.themeFill = c:CreateTexture(nil, "BACKGROUND", nil, 7)
        c.themeFill:SetPoint("TOPLEFT", 2, -2)
        c.themeFill:SetPoint("BOTTOMRIGHT", -2, 2)
        if c.HookScript then
            c:HookScript("OnMouseDown", function(self) self.themeDown = true; Fill(self) end)
            c:HookScript("OnMouseUp", function(self) self.themeDown = nil; Fill(self) end)
            c:HookScript("OnEnable", Fill)
            c:HookScript("OnDisable", Fill)
            c:HookScript("OnShow", Fill)
        end
    end
    local a = th.button and 0 or 1
    for _, t in ipairs({ c.Left, c.Middle, c.Right }) do t:SetAlpha(a) end
    Fill(c)
end

local function Paint(x)
    local th, o, kind = T:Get(), x.obj, x.kind
    if kind == "window" or kind == "box" then
        if o.SetBackdropColor then
            local c = kind == "box" and th.list or th.bg
            o:SetBackdropColor(c[1], c[2], c[3], c[4])
            local b = th.border
            local k = kind == "box" and 0.6 or 1
            o:SetBackdropBorderColor(b[1] * k, b[2] * k, b[3] * k, b[4])
        end
        if kind == "window" then
            -- the faction crest, very faint, behind the content
            if not rawget(o, "crest") then
                o.crest = o:CreateTexture(nil, "BACKGROUND", nil, 1)
                o.crest:SetSize(x.alpha or 150, x.alpha or 150)
                o.crest:SetPoint("CENTER", o, "CENTER", 0, 0)
            end
            local ok = o.crest:SetTexture(th.crest)
            o.crest:SetAlpha(0.07)
            o.crest:SetShown(ok ~= false)
        end
    elseif kind == "tree" then
        -- every red game button (UIPanelButtonTemplate: Left/Middle/Right) under it;
        -- tabs (they have LeftActive) keep their own art
        local seen = {}
        local function Walk(f, depth)
            if depth > 8 or seen[f] then return end
            seen[f] = true
            for _, c in ipairs({ f:GetChildren() }) do
                if type(c) == "table" then
                    local l, m, r = rawget(c, "Left"), rawget(c, "Middle"), rawget(c, "Right")
                    if l and m and r and not rawget(c, "LeftActive") and l.SetAlpha then
                        T:SkinButton(c, th)
                    end
                    Walk(c, depth + 1)
                end
            end
        end
        Walk(o, 0)
    elseif kind == "title" then
        o:SetTextColor(th.title[1], th.title[2], th.title[3])
    elseif kind == "accent" then
        o:SetColorTexture(th.accent[1], th.accent[2], th.accent[3], x.alpha or 1)
    end
end

-- kind: "window" (backdrop + crest; alpha = crest size), "box" (list backdrop),
-- "tree" (game buttons inside a frame; register once its buttons exist),
-- "title" (font string), "accent" (texture; alpha = its alpha)
function T:Skin(obj, kind, alpha)
    if not obj then return end
    local x = { obj = obj, kind = kind, alpha = alpha }
    skinned[#skinned + 1] = x
    pcall(Paint, x)
end

function T:Apply()
    for _, x in ipairs(skinned) do pcall(Paint, x) end
end

-- the faction is only known for sure once the character is in the world
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function() T:Apply() end)
