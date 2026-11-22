-- Options panel: Options > AddOns > Milkshakson > Trader
local _, ns = ...
local L = ns.L

function ns:BuildOptions(db)
    local UI = MilkshaksonUI
    if not UI then return end
    local R = function() if ns.Refresh then ns.Refresh() end end

    local p = UI:NewPanel("Trader", L.CFG_DESC)

    UI:Section(p, L.CFG_HISTORY)
    UI:Check(p, L.CFG_CHAT, nil, function() return db.chat end, function(v) db.chat = v end)
    UI:Check(p, L.CFG_TOOLTIP, nil, function() return db.tooltip end, function(v) db.tooltip = v end)
    UI:Slider(p, L.CFG_MAX, 500, 20000, 500, "%d", function() return db.maxRecords end,
        function(v) db.maxRecords = v; ns.Store:Prune(); R() end, L.CFG_MAX_TIP)
    UI:Buttons(p, {
        { L.CFG_OPEN, function() ns:Toggle(true) end },
        { L.CFG_EXPORT, function() ns:ShowExport() end },
        { L.CFG_CLEAR, function() ns:AskClear() end },
    })

    UI:Section(p, L.CFG_DATA)
    UI:Note(p, L.CFG_DATA_NOTE)
    p.y = p.y - 12

    UI:Section(p, L.CFG_LANGUAGE)
    UI:Language(p, ns, db, R)

    UI:Support(p)

    ns.optionsPanel = p
    ns.optionsCategory = UI:Register(p, "Trader")
end

function ns:OpenOptions()
    if MilkshaksonUI then MilkshaksonUI:Open(ns.optionsCategory) end
end
