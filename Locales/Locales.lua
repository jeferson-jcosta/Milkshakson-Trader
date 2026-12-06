-- Locale system. Load this file first, then enUS.lua, then any language packs.
-- To add a language: copy Locales/enUS.lua to Locales/<code>.lua (e.g. deDE.lua),
-- change the code in NewLocale(), translate the strings and list the file in the .toc.
--
-- Translation packs (no change to this addon): another addon fills
--   MilkshaksonLocalePacks["<this addon's folder>"]["<code>"] = { _name = "Deutsch", KEY = "text", ... }
-- with the keys of Locales/enUS.lua (missing keys stay in English). Name it
-- "Milkshakson-Translations" and it loads first (## OptionalDeps in the .toc);
-- any other name is read at login too. The language picker lists its languages.

local ADDON, ns = ...

ns.Locales = {}
ns.L = {}

-- Returns the string table for a locale code. Missing keys fall back to English.
function ns:NewLocale(code, name)
    local t = { _name = name or code }
    ns.Locales[code] = t
    return t
end

-- Languages from translation packs; this addon's own strings win.
local function LoadPacks()
    local packs = type(_G.MilkshaksonLocalePacks) == "table" and _G.MilkshaksonLocalePacks[ADDON]
    if type(packs) ~= "table" then return false end
    for code, t in pairs(packs) do
        if type(code) == "string" and type(t) == "table" then
            local mine = ns.Locales[code] or ns:NewLocale(code, t._name)
            for k, v in pairs(t) do
                if mine[k] == nil then mine[k] = v end
            end
        end
    end
    return true
end

-- Picks the locale: manual override > game client locale > enUS.
function ns:ApplyLocale(override)
    LoadPacks()
    ns.localeOverride = override
    local code = override
    if not (code and ns.Locales[code]) then
        code = GetLocale()
        if not ns.Locales[code] then code = "enUS" end
    end
    local base = ns.Locales.enUS
    local chosen = ns.Locales[code]
    setmetatable(ns.L, { __index = function(_, k)
        return chosen[k] or base[k] or k
    end })
    ns.localeCode = code
    return code
end

function ns:AvailableLocales()
    LoadPacks()
    local list = {}
    for code in pairs(ns.Locales) do list[#list + 1] = code end
    table.sort(list)
    return list
end

-- A pack that loaded after this addon: its language is applied at login.
if CreateFrame then
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", function(_, event)
        if event ~= "PLAYER_LOGIN" then return end
        f:UnregisterAllEvents()
        if ns.localeCode and LoadPacks() then ns:ApplyLocale(ns.localeOverride) end
    end)
end
