-- Options panel: Options > AddOns > Milkshakson > Trader
local _, ns = ...
local L = ns.L

function ns:BuildOptions(db)
    local UI = MilkshaksonUI
    if not UI then return end
    local R = function() if ns.Refresh then ns.Refresh() end end

    local root = UI:NewPanel("Trader", L.CFG_DESC)
    if UI.FairPlay then UI:FairPlay(root, ns.localeCode) end -- fair play notice (all Milkshakson addons)
    -- settings grouped in tabs (lib v16; older lib: one long page with sections)
    local function Tab(name, section)
        if UI.Tab then return UI:Tab(root, name) end
        UI:Section(root, section or name)
        return root
    end

    local p = Tab(L.TAB_GENERAL, L.CFG_LOOK)
    if UI.Tab then UI:Section(p, L.CFG_LOOK) end
    UI:Note(p, L.CFG_THEME)
    UI:Radio(p, { { "auto", L.CFG_THEME_AUTO }, { "alliance", L.CFG_THEME_ALLIANCE }, { "horde", L.CFG_THEME_HORDE } },
        function() return db.theme or "auto" end, function(v) db.theme = v; ns.Theme:Apply() end)
    -- the tab /tr and the minimap icon open on
    UI:Note(p, L.CFG_HOME)
    UI:Radio(p, { { "history", L.HUB_TAB_HISTORY }, { "ah", L.HUB_TAB_AH }, { "crates", L.HUB_TAB_CRATES } },
        function() return db.homeTab or "history" end, function(v) db.homeTab = v end)

    UI:Section(p, L.CFG_PROFILE)
    UI:Note(p, L.CFG_PROFILE_NOTE)
    UI:Radio(p, { { "account", L.CFG_PROFILE_ACCOUNT }, { "char", L.CFG_PROFILE_CHAR } },
        function() return db.profile or "account" end, function(v) ns:SetProfile(v) end)

    UI:Section(p, L.CFG_LANGUAGE)
    UI:Language(p, ns, db, R)

    UI:Section(p, L.CFG_DATA)
    UI:Note(p, L.CFG_DATA_NOTE)
    p.y = p.y - 12

    UI:Buttons(p, { { L.WHATS_NEW, function() if ns.ShowWhatsNew then ns:ShowWhatsNew(true) end end } })
    UI:Support(p)

    p = Tab(L.CFG_HISTORY)
    UI:Check(p, L.CFG_CHAT, nil, function() return db.chat end, function(v) db.chat = v end)
    UI:Check(p, L.CFG_TOOLTIP, nil, function() return db.tooltip end, function(v) db.tooltip = v end)
    UI:Slider(p, L.CFG_MAX, 500, 20000, 500, "%d", function() return db.maxRecords end,
        function(v) db.maxRecords = v; ns.Store:Prune(); R() end, L.CFG_MAX_TIP)
    UI:Buttons(p, {
        { L.CFG_OPEN, function() ns.Hub:Open("history") end },
        { L.CFG_EXPORT, function() ns:ShowExport() end },
        { L.CFG_CLEAR, function() ns:AskClear() end },
    })

    p = Tab(L.TAB_AH, L.CFG_AH)
    if UI.Tab then UI:Section(p, L.CFG_AH) end
    UI:Note(p, L.CFG_AH_NOTE)
    p.y = p.y - 6
    UI:Check(p, L.CFG_AH_PANEL, nil, function() return db.ahPanel end, function(v) db.ahPanel = v end)
    UI:Slider(p, L.CFG_AH_CUT, 0, 20, 1, "%d%%", function() return db.ahCut end,
        function(v) db.ahCut = v; ns.Flip:Reevaluate() end, L.CFG_AH_CUT_TIP)
    UI:Slider(p, L.CFG_AH_PCT, 0, 100, 5, "%d%%", function() return db.ahMinPct end,
        function(v) db.ahMinPct = v; ns.Flip:Reevaluate() end)
    UI:Slider(p, L.CFG_AH_PROFIT, 0, 100, 1, "%ds", function() return math.floor((db.ahMinProfit or 0) / 100) end,
        function(v) db.ahMinProfit = v * 100; ns.Flip:Reevaluate() end)
    UI:Slider(p, L.CFG_AH_DURATION, 1, 3, 1, "%d", function() return db.ahDuration end,
        function(v) db.ahDuration = v; ns.Flip:Reevaluate() end, L.CFG_AH_DURATION_TIP)
    -- many cheap units may never sell: warn (the player still decides)
    UI:Slider(p, L.CFG_AH_BULK_QTY, 0, 200, 5, "%d", function() return db.ahBulkQty or 0 end,
        function(v) db.ahBulkQty = v; ns.Flip:Reevaluate() end, L.CFG_AH_BULK_TIP)
    UI:Slider(p, L.CFG_AH_BULK_UNIT, 5, 500, 5, "%d|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
        function() return math.floor((db.ahBulkUnit or 0) / 100) end,
        function(v) db.ahBulkUnit = v * 100; ns.Flip:Reevaluate() end, L.CFG_AH_BULK_TIP)
    UI:Buttons(p, {
        { L.CFG_AH_OPEN, function() ns.Hub:Open("ah") end },
        { L.CFG_AH_LIST, function() ns.Flip:ToggleWatchFrame(true) end },
        { L.CFG_AH_PROBE, function() ns:ProbeAH("") end },
    })
    UI:Note(p, L.CFG_AH_PANEL_POS)
    UI:Buttons(p, {
        { L.CFG_AH_PANEL_RESET, function() ns.Flip:ResetPanel() end },
    })

    p = Tab(L.CFG_CRATES)
    UI:Check(p, L.CFG_CRATE_TIP, L.CFG_CRATE_TIP_TIP, function() return db.crateTip ~= false end, function(v) db.crateTip = v end)
    UI:Check(p, L.CFG_CRATE_BAG, nil, function() return db.crateBag ~= false end, function(v) db.crateBag = v; ns.Crates:SyncBag() end)
    UI:Check(p, L.CFG_CRATE_BANK, nil, function() return db.crateBank ~= false end, function(v) db.crateBank = v end)
    UI:Buttons(p, { { L.CFG_CRATE_OPEN, function() ns.Crates:Toggle() end } })

    p = Tab(L.CFG_TOOLS)
    UI:Buttons(p, {
        { L.CFG_STATUS, function() ns:Status() end },
        { L.CFG_PROBE, function() ns:Probe() end },
        { L.CFG_RESET, function() ns:ResetPosition() end },
    })
    -- own row: a 4th button on the line above runs off the panel's right edge
    UI:Buttons(p, { { L.CFG_CRATE_DBG, function() ns.Crates:ShowDebug() end } })

    ns.optionsPanel = root
    ns.optionsCategory = UI:Register(root, "Trader")
end

function ns:OpenOptions()
    if MilkshaksonUI then MilkshaksonUI:Open(ns.optionsCategory) end
end
