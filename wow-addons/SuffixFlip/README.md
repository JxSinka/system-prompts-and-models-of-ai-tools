# SuffixFlip

Auction house flipping for WoW Forever (1.60.x, interface 16001), built around the method in [TECHNIQUE.md](../TECHNIQUE.md). This is original code. The video's own addon was never released.

**Not yet run in the live game.** I tested it against a simulated client and checked each API call, event and template against Blizzard's `forever` UI source. The first thing to type in game is `/sflip check`, which names anything your client lacks.

## Install

On a Mac, copy the `SuffixFlip` folder to `/Applications/World of Warcraft/_forever_/Interface/AddOns/`, then restart the game. Open an auctioneer and click the SuffixFlip tab.

## First day

1. Press **Full Scan** once. It loads item names and vendor prices, so the first pass fills in for a minute.
2. With only silver, use **Vendor** and the Linen Bag line under it. A max price of 0 follows your purse, up to 1g an item. The side panel also lists commodity gaps from the scan: a cheap pile well under the next one.
3. Open **Suffix** and press Start Scan. Everything starts under "Worth a look", marked `est`, because no sales have been seen. Leave it scanning: it follows single auctions and records the ones that vanish before they could have expired.
4. Once a name has three sales it can appear under **Ready**. Check reads the live price; the second click buys.
5. Collect your mail, open **Post** and click through the queue before you log off. It ticks only what the addon bought; your own things sit at the bottom, unticked.

## The tabs

| Tab | What it does |
|---|---|
| Suffix | Finds names listed at the plain item's price. Ready means every rule on the left passed. |
| Vendor | Items under vendor price, greens worth disenchanting, Linen Bag break-even. A button at any merchant sells what this tab bought. |
| Dip Watch | Watches three commodities, buys 33% of the stock under your price (all of it for a gap), charts the wall. If the profit check fails, buying takes a second press. |
| Post | Prices and lists your purchases: 1c under a cheaper copy while your required profit holds. One copy too cheap to follow is ignored ("at market, copy under"); two or more hold the item back. When the purse can't cover a 24h deposit it steps down to 8h, then 2h. |
| Cancel | Marks undercuts still worth chasing after the lost deposit. |
| Names | The multiplier table. Grey is the video's, green is learned from your scans. |

## How a resale price is chosen

With enough sales, it is their median. TradeSkillMaster's region average comes next if you run it. After that comes the estimate: the median price of the item's other suffixes, times the multiplier for that name and armor type, less 20%. Whatever the source, the price is capped 1c under the next copy with the same name. Estimates never count as Ready.

A vanished auction may have been cancelled instead of bought. Relists by the same seller are thrown out, but plain cancels slip through, so untick "Count vanished as sold" to trust only your own sales. A vanished price more than three times what the name should fetch is ignored, as is a dear copy that goes while a cheaper one stays.

"Gold in one buy" at 0 scales with your purse: up to half of it while you're poor, a quarter in the middle, a tenth once you're rich. Commodity prices use the middle of the last nine hourly lows and skip a few bait units at the front of the pile.

## Limits

- The game only accepts purchases, posts and cancels from a click, so nothing happens unattended.
- Where Forever stores a suffix isn't documented, so the addon reads it from the item's name and accepts both known link formats.
- "Wheel buys" copies the video: one notch checks, the next buys. It is off by default. The video shows it working; I have no other proof. If the game blocks it, the addon switches it off and says so.
- Disenchant values use Classic drop rates, because nobody has published Forever's.
- The suffix table ships in English. Other languages learn from scans.
- TradeSkillMaster support is written from memory of its public API and is skipped if a call fails.

## Commands

`/sflip check` tests the client, `/sflip stats` prints profit by day, `/sflip value [link]` prices an item, `/sflip goal 1000` sets the footer goal, `/sflip thread 10` sets the Coarse Thread price in copper, `/sflip tooltip` toggles tooltip lines, `/sflip market <name>` switches price data when a character shares a realm under another name, `/sflip forget [link]` drops an item you used or lost from the cost records, `/sflip reset sales` forgets learned sales.

## Tests

From `wow-addons`: `lua5.1 tests/run.lua` runs the suite (83 tests, set `CLASSIC_LINKS=1` for the other link format), `lua5.1 tests/render.lua <dir>` draws every tab as HTML, `lua5.1 tests/bench.lua` times a 15,000-name scan, and `python3 tests/check_api.py <wow-ui-source>` checks API use against a checkout of Blizzard's `forever` source.
