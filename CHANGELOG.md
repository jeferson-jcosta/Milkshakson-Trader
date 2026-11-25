# Changelog - Milkshakson - Trader

## Unreleased
- `/tr probe ah [itemID]`: checks the Auction House API of the client and, with the Auction House open, runs one real search (Linen Cloth by default) and a deposit calculation; result saved in `MilkshaksonTraderDB.lastProbe`. First step towards buy/resell suggestions.
- Options: "Buy me a coffee" moved to the top of the page, highlighted, with PayPal and PIX buttons that show the link ready to copy (addons can't open the browser). Shared UI library v8.

## 0.1.0
- First version (pilot): trades with other players are saved when the game confirms them (items with count, money both ways, the "will not be traded" slot, player, realm, zone, character, date).
- History window: search, totals (received / paid / net), notes and delete from the right-click menu.
- Chat summary after each trade, item tooltip with the trade history of the item (both optional, on by default).
- CSV export. `/tr probe` lists the trade API the client has.
- Data format ready for a future sync to a remote database (stable ids, change counter, tombstones): see SYNC.md.
