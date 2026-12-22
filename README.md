# 💰 Milkshakson - Trader

> **Trade log, Auction House flipping and Waylaid Crates helper for WoW: Forever.** One window, three tabs: **Trades**, **Auctions**, **Crates**. You confirm every purchase.

- **Trades:** a history of your trades with other players, Auction House sales and vendor sales: what you gave, what you received (items and gold), with whom, where and when. Filters by type and period, totals, notes, CSV export.
- **Auctions:** buy & resell suggestions and vendor flips (items listed for less than an NPC pays) beside the Auction House.
- **Crates:** for every Waylaid Crate in your bags, what each bundle needs, what you already have and the cheapest one to complete for Merchant's Favor.

> ⚠️ **Beta — use at your own risk.** The Auction House part is still being tested: prices, profits and suggestions can be wrong. Every purchase and sale is your decision; the addon never buys or sells on its own and guarantees no profit. The buy & resell panel shows this notice the first time it opens (the orange "beta" tag next to its title shows it again).

## ⚙️ How it works

Trade normally. When the game says **Trade complete**, the trade is saved (cancelled trades are not). A summary is printed in the chat.

- `/tr` opens the history of the character you are playing (tick **All characters** for every character of the account): newest first, search by player, item, zone or note; totals (received, paid, net) for what is listed.
- Hover a trade for every item, the zone, your character and the "will not be traded" slot (enchant services).
- Right-click a trade: add a note ("sold the 20 linen") or delete it.
- Item tooltips show how many times you gave / received the item and the last trade.
- **Export**: the list (with the current search) as CSV, to paste into a spreadsheet.

Only the game's own trade window is used. No other addon needed.

## 🏛️ Auction House

At the Auction House a panel opens beside it: buy & resell suggestions (Whole AH, Popular, My list) and the **Vendor** tab — items listed for less than an NPC vendor pays. Buy them (you confirm every purchase), take them from the mailbox, and at any merchant the button "Sell AH buys" sells only what you bought for this.

The AH shows what is listed, not what sells: when a bargain is **many cheap units** (default 20+ at 1 gold or less each, set in Options) it is marked with a warning, and the purchase window says so — buying stays your call.

Every tab has its own **search box** (item name or ID), and can be **sorted** (name, profit, price, quantity, most recent) and **grouped by type** (the game's item type: Recipe - Tailoring, Trade Goods - Cloth, Quest...). The **To use** tab keeps the items you will use yourself (recipes, cloth for first aid...): they are never offered for sale.

**Profile** (Options): the same lists for the whole account, or separate lists per character (My list, Ignored, bought items, To use).

## 📦 Waylaid crates

Mouse over a waylaid crate: for each bundle it accepts, how many you already have (bags and banks) and what the missing part costs at the Auction House, the cheapest marked. `/tr crates` lists every crate in your bags (and, while the bank is open, the ones in the bank, marked "in the bank"; opening the bank opens the list); "Search" opens the game's Auction House search (you buy there yourself). Everything is read from the crate's own tooltip.

## ⌨️ Commands

| Command | |
| --- | --- |
| `/tr` (also `/mtr`, `/trader`, `/mtrader`) | The Trader window on its home tab (Options) |
| `/tr history` | Trades tab |
| `/tr ah` | Auctions tab (buy & resell) |
| `/tr config` | Options |
| `/tr export` | CSV export window |
| `/tr crates` | Waylaid crates: what each crate accepts, what you have, cheapest bundle |
| `/tr debug crates` | Copies the crate tooltips as the game gives them (diagnostic) |
| `/tr status` | How many trades are saved |
| `/tr probe` | Checks which trade functions/events this game client has |
| `/tr reset` | Reset the window position |
| `/tr clear` | Delete the whole history (asks first) |
| `/tr lang <code\|auto>` | Language |

## 💾 Where the data is

`WTF\Account\<account>\SavedVariables\Milkshakson-Trader.lua`. Removing the addon keeps it; deleting that file or the WTF folder loses it. Export or copy the file to keep a backup.

The format is ready for an optional companion app that copies the history to a remote database: see [SYNC.md](SYNC.md).

## 📄 License

MIT

## 🌐 Translation packs

English and Portuguese come with the addon (Options > Language; Auto follows your game client). Another language can come from a separate addon, without changing this one: it fills

```lua
MilkshaksonLocalePacks = MilkshaksonLocalePacks or {}
MilkshaksonLocalePacks["Milkshakson-Trader"] = MilkshaksonLocalePacks["Milkshakson-Trader"] or {}
MilkshaksonLocalePacks["Milkshakson-Trader"].deDE = { _name = "Deutsch", --[[ keys of Locales/enUS.lua ]] }
```

Missing keys stay in English. Named `Milkshakson-Translations`, it loads before the addon. Names of the game's things (zones, dungeons, items) always come from the game, in your client's language.
