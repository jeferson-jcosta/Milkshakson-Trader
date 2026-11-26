-- Theme: Alliance (blue) or Horde (red) colors for the Trader windows.
-- settings.theme = "auto" (the character's faction), "alliance" or "horde".
-- Windows register what to paint with Theme:Skin(); Theme:Apply() repaints all.
local _, ns = ...
local T = {}
ns.Theme = T

T.THEMES = {
    alliance = {
        bg = { 0.03, 0.06, 0.14, 0.92 }, border = { 0.35, 0.55, 1, 1 },
        title = { 0.6, 0.8, 1 }, accent = { 0.4, 0.65, 1 }, list = { 0.02, 0.04, 0.10, 0.88 },
        crest = "Interface\\Timer\\Alliance-Logo",
    },
    horde = {
        bg = { 0.13, 0.03, 0.02, 0.92 }, border = { 0.9, 0.25, 0.15, 1 },
        title = { 1, 0.45, 0.3 }, accent = { 1, 0.35, 0.2 }, list = { 0.08, 0.02, 0.01, 0.88 },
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
    elseif kind == "title" then
        o:SetTextColor(th.title[1], th.title[2], th.title[3])
    elseif kind == "accent" then
        o:SetColorTexture(th.accent[1], th.accent[2], th.accent[3], x.alpha or 1)
    end
end

-- kind: "window" (backdrop + crest; alpha = crest size), "box" (list backdrop),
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
