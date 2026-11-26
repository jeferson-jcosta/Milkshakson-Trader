# Changelog - Milkshakson - Trader

## Unreleased
- "Show: All / Only opportunities" under the list (Whole AH, Popular, My list): only the items you can flip now (My list also keeps what you bought and still have to post). Remembered.
- During a search the flips are listed **as soon as they are found** (up to 5 rows, Buy works right away) with the goblin walking in a strip under them; the search pauses while a purchase is being confirmed and goes on after.
- Popular and My list: items you can flip now (a Buy suggestion) come first, biggest profit on top; then the rest.
- New filter: **minimum profit per item**, typed in the AH panel next to "Max per buy" (e.g. 5c or 1s; empty = any). Your gold moved to the title bar, next to the gear. A buy is only suggested (and only confirmed at the quoted price) when every item gives at least that much profit after the AH cut and deposit.
- Purchase confirmation redone: solid window with a title, the item (icon, name in its quality color, quantity), a table with Total (and price each), Planned resale and Profit (green), the "price went up" warning in red, and Buy / Cancel buttons.
- **Alliance / Horde theme** for every Trader window: blue or red background and border, title and highlight colors, buttons (Alliance: the window's dark blue with a blue border instead of the game's red ones; lighter on hover, darker when pressed, grey border when disabled; text boxes keep the game's look), and the faction crest faint in the background. Options > Appearance: My faction (default), Alliance or Horde.
- **Options gear** at the top of the AH panel and of the search list window.
- AH panel tabs are real tabs now (the game's top tab style, sitting on the list); the selected one is clearly raised. (Clients without that template get buttons with a gold bar under the selected one.)
- Scroll bars on the AH panel list and the search list window when there are more items than fit (drag, click the track or use the wheel).
- While a search runs (full scan, bargain search, "Search my list", "Search popular") the other buttons and tabs hide; a goblin (Gazlowe) walks back and forth in the list and cheers when the search finds a flip, with the progress under it; and a **Stop** button ends the search. A single price check (Buy refresh, "Check") does not hide anything.
- **Popular** tab (uses **Auctionator**, optional): the items that trade steadily on your realm, from Auctionator's price history of the last 14 days — seen on most days, many listed, stable price. Bargains (last price 20%+ under the average) come first. "Search popular" checks the current prices of the top 30 and shows the flips; "Check" checks one. Without Auctionator the tab says it needs it; the rest of the panel works the same. Auctionator keeps no sales, so this is "steadily traded", not "most sold". (ptBR: "Negociados".)
- Bargain search: items the Trader has no usual price for use Auctionator's average when it is installed.
- Item tooltips in the panel show Auctionator's days seen / listed per day / average price.
- Panel 50 px wider (four tabs).
- AH panel list redone: bordered box, striped rows, hover highlight, icon border and name in the item's quality color, "1-8 of N" under it; the buttons no longer cover the text.
- Red "x" on every row: a suggestion is ignored; something you bought opens a menu (remove from the list / ignore the item); in "My list" it takes the item out of your search list.
- AH panel: **ignore list**. The "x" on a suggestion hides that item for good (e.g. items someone lists but that can't be resold); it is skipped by scans and bargain searches. Tab **Ignored** lists them with **Restore**. Adding an item to your search list also takes it out of the ignore list. Tabs renamed: Whole AH / My list / Ignored.
- Buy: the confirmation only appears when the purchase is still profitable at the price the game quotes; otherwise it is cancelled and the message shows the loss (losses were shown as positive numbers).
- Sell: first checks the current price (if older than a minute), then says whether it is worth it — cheapest now, your price 1c under it, what you get after the cut and deposit, profit — and only then fills the Sell tab. When the market is under your break-even it says so and does not fill it.
- Buy: when the prices of the item are older than a minute (from a scan), the first click checks the current prices and updates the row (or says the flip is gone); a second click buys.
- Selling: the "Sell tab" button puts the item in the game's Sell tab with the suggested price and quantity; you check it and click the game's Create Auction. (Posting straight from an addon is ignored by the game on Forever.)
- All Trader messages also go to the "Milkshakson-Addons" conversation in Milkshakson-Phone when it is installed (optional).
- Post: one stack per posting (a quantity bigger than the stack got no answer from the game; press Post again for the next stack); PostCommodity's return value is "needs confirmation" (per Blizzard's API doc), now handled with our confirm; when the Auction House is busy it retries once after 3 s; Blizzard's own post warning popup is replaced by ours.
- AH messages also show on a line at the bottom of the AH panel (the chat window may be hidden by a chat replacement such as Milkshakson-Phone).
- Post: works for non-commodity items too (PostItem), rounds to whole silver if the AH requires it, handles the game's second confirmation, looks in the reagent bag, and reports every failure in the chat (details in `ahLastPost`). The confirmation shows the item name.
- AH panel: hovering a row shows the item tooltip plus usual price, what is on sale now (cheapest first) and the cost / net / deposit / profit of the suggestion.
- Item names that the game had not loaded yet showed blank: now they load and appear.
- Bought items: no Post button when nothing is in your bags; the row says "pick them up at the mailbox" or "posted, waiting for buyers".
- "Whole AH" tab: every row has "+ List" / "In list", whatever found it (quick scan, full scan, list search) and also for items you bought. "My list" tab shows only items of your search list.
- **Find bargains** (no 15 min wait): an empty Auction House search lists every item with its lowest price; items 20% or more under their usual price (remembered from full scans and searches) and your search list are then checked one by one. The full scan stays for every price of every item.
- Scan suggestions: "+ List" button adds the item to your search list; items already in it show "In list".
- Suggestions ignore fake resale prices: the price to undercut must have real supply near it (within +50%, at least a quarter of what you would buy). A single overpriced listing above a cheap wall no longer gives "12963%" suggestions.
- Posting never suggests a price below your break-even (what you paid + deposit, after the cut); when the market is below it, the row and the confirmation warn you.
- AH panel tabs: "Whole AH (scan)" and "My list". "Search my list" opens the list tab: every item of your list with its suggestion, or its cheapest price when there is no profitable flip.
- Search list: type part of a name and pick from the suggestions (items from your scans, searches, bags and list; with the Auction House open it also searches the AH by name). Enter adds the first suggestion.
- Everything the slash commands do is also in the interface: AH panel "My list" button opens the search list (add by dragging an item onto it, or by ID or name; x removes); options page buttons for the AH panel, the search list, AH/trade API checks, status and window reset. Changing the AH options recalculates the suggestions.
- AH panel: your gold and a "Spend now" box (e.g. `50s`, `1g 20s`; empty = all your gold); suggestions are recalculated to fit it and when your gold changes.
- **Auction House: buy & resell** (panel beside the Auction House, `/tr ah`). Full scan of the Auction House (the game allows one every ~15 min) or price search of your list (`/tr watch <itemID>`); for every stackable item it finds how many of the cheapest listings to buy and resells them 1c under the next price, after the AH cut and the deposit, within your gold and the minimum profit (silver and %). **Buy**: the game quotes the real price and you confirm (warns if the price went up). **Post**: price prefilled 1c under the cheapest listing, editable, deposit shown, you confirm. Purchases and sales are saved in the history (`ah_buy` / `ah_sale`); the real AH cut is learned from the "auction successful" mail. Options: panel, cut (until learned), minimum profit, duration.
- `/tr probe ah [itemID]`: checks the Auction House API of the client and, with the Auction House open, runs one real search (Linen Cloth by default) and a deposit calculation; result saved in `MilkshaksonTraderDB.lastProbe`. First step towards buy/resell suggestions.
- Options: "Buy me a coffee" moved to the top of the page, highlighted, with PayPal and PIX buttons that show the link ready to copy (addons can't open the browser). Shared UI library v8.

## 0.1.0
- First version (pilot): trades with other players are saved when the game confirms them (items with count, money both ways, the "will not be traded" slot, player, realm, zone, character, date).
- History window: search, totals (received / paid / net), notes and delete from the right-click menu.
- Chat summary after each trade, item tooltip with the trade history of the item (both optional, on by default).
- CSV export. `/tr probe` lists the trade API the client has.
- Data format ready for a future sync to a remote database (stable ids, change counter, tombstones): see SYNC.md.
