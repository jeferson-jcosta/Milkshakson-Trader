-- Release notes shown once after an update (MilkshaksonUI:WhatsNew) and by the
-- "What's new" button in Options. Newest first; en = English, pt = Portuguese.
-- At each release: add the new version on top (from CHANGELOG.md).
local ADDON, ns = ...

ns.NOTES = {
    { v = "0.4.0",
      en = {
        "**What's new:** this window. It opens once after each update; Options > General > What's new shows it again.",
        "**Crates in the bank:** opening the bank opens the crates list when you have crates, and the crates kept in the bank are listed too, marked \"in the bank\". It closes with the bank (Options > Waylaid crates to turn it off).",
      },
      pt = {
        "**Novidades:** esta janela. Abre uma vez depois de cada atualização; Opções > Geral > Novidades mostra de novo.",
        "**Caixotes no banco:** abrir o banco abre a lista de caixotes quando você tem caixotes, e os caixotes guardados no banco também aparecem, marcados \"no banco\". Fecha junto com o banco (Opções > Caixotes extraviados para desligar).",
      } },
    { v = "0.3.1",
      en = {
        "**Options in tabs:** one subject per tab instead of one long page.",
        "**Crates: \"Search prices\" finds what \"Search\" finds** (one search: the game's Auction House search box, the item's name when known, else the singular, then the crate's own name).",
        "**Crates: bundle names without the preposition** (\"20 of Dream Dust\" is the item \"Dream Dust\").",
      },
      pt = {
        "**Opções em abas:** um assunto por aba em vez de uma página longa.",
        "**Caixotes: \"Buscar preços\" acha o que \"Buscar\" acha** (uma busca só: a caixa de busca da Casa de Leilões do jogo, o nome do item quando conhecido, senão o singular, depois o nome do caixote).",
        "**Caixotes: nomes sem a preposição** (\"20 de Pó Onírico\" é o item \"Pó Onírico\").",
      } },
    { v = "0.3.0",
      en = {
        "**One Trader window with tabs:** Trades, Auctions (buy & resell) and Crates.",
        "**Trades:** header with totals, filters by type (players, Auction House, vendor) and period.",
        "**Waylaid crates:** per bundle, how many you have and what the missing part costs at the Auction House, the cheapest marked; \"Search\" opens the game's own search (you buy there yourself).",
      },
      pt = {
        "**Uma janela do Trader com abas:** Trocas, Leilões (comprar e revender) e Caixotes.",
        "**Trocas:** cabeçalho com totais, filtros por tipo (jogadores, Casa de Leilões, vendedor) e período.",
        "**Caixotes extraviados:** por pacote, quanto você tem e quanto custa o que falta na Casa de Leilões, o mais barato marcado; \"Buscar\" abre a busca do próprio jogo (você compra lá).",
      } },
}

local function Version()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and get(ADDON, "Version") or "?"
end

function ns:ShowWhatsNew(force)
    local UI = MilkshaksonUI
    if not (UI and UI.WhatsNew) then return end
    local St = ns.Store
    local db = St and St.DB and St:DB() and St:Settings() or nil
    UI:WhatsNew({ title = "Trader", addon = ADDON, accent = ns.Theme and ns.Theme:Get().accent, version = Version(), notes = ns.NOTES,
        db = db, lang = ns.localeCode, force = force })
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function()
    f:UnregisterAllEvents()
    ns:ShowWhatsNew(false)
end)
