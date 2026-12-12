# Revamp plan — iOS first

**Status:** this version approved by Jimmy on 2026-12-05 ("this is the version
I want to build"). It replaces the plan first opened on 2026-12-03, which was
built around named setups and a five-question screen; Jimmy rejected that as
convoluted.

**Built 2026-12-05 to 2026-12-06:** all fifteen rows of §6 are on `main`
(PRs #400 to #416). What was decided along the way, what only Jimmy can turn
on, and what nobody could check are in
[`agent-system/REVAMP_BUILD_WATCH.md`](../agent-system/REVAMP_BUILD_WATCH.md)
under "Delivery".

**Next, approved 2026-12-06:** Slice E, a second pass on Today (§6): the market
row on top with a trend panel per index, and followed stocks inside "Prices you
care about". Four rows, E1 to E4, not started.

**Scope:** the iOS app. The website follows only after Jimmy has seen the iOS
version, with its own plan. Backend work here is written to serve both.

**How it is built:** backend PRs first, then one iOS building session, one
small PR per item in §6. On 2026-12-05 Jimmy made the planning session the
build's reviewer and merger: it signs off and merges a revamp-build PR that
checks out, collects small issues without blocking, and stops the build if it
leaves this plan. The log is
[`agent-system/REVAMP_BUILD_WATCH.md`](../agent-system/REVAMP_BUILD_WATCH.md).
PRs outside the revamp are still merged only when Jimmy names them.

**Prototype Jimmy approved:** <https://claude.ai/artifact/CXHPLCmLEfaJQxMokfz5W5>
(private to his account). Its source is
[`docs/revamp-prototype/Main.dc.html`](revamp-prototype/Main.dc.html). Use it
for screen order, copy and arithmetic. Every company and number in it is made
up, and its odds and duration figures come from a formula written for the
prototype, not from a replay of prices. Its logic was run across every screen
and input without error; it was never looked at rendered by the session that
wrote it.

---

## 1. What the product is for

Jimmy's words, 2026-12-05:

> our app is trying to make a user trade smarter. By smarter, it means we give
> them more information. We help them conduct a quick calculated risk, and we
> help them to monitor the status and track the momentum clearly.

**Who:** someone who trades from a phone and cannot sit at a PC drawing charts.

**The exchange:** broker apps hand over raw material (a chart with fifty
indicators, a news feed) and leave the working to the user. Livermore hands
over the worked answer: a sentence and a number in place of a chart to read, a
calculator in place of a spreadsheet, a monitor in place of watching a screen.

**Two rules for earning trust**, on every screen:

1. **Show the working.** Every insight opens to its arithmetic.
2. **Link the chart.** Wherever the app reads the price directly, the user can
   see that read drawn on a chart.

And one for credibility: **every term and method has an explanation a tap
away**, naming what it means, how it is calculated and where the method comes
from. Where there is no outside source the card says so.

**Livermore never places an order.** A trade is considered, watched and
reminded. It is placed in the user's broker app.

---

## 2. The factors behind a trade, and where each lives

| Factor | The user's question | Where |
|---|---|---|
| Attention | "Why am I looking at this?" | **Today** (home) |
| Momentum | "Is it going my way, and is that changing?" | **Company page, Price tab** |
| Timing | "Is this a good price?" | **Consider a trade** |
| Odds | "Does this usually work?" | **Consider a trade** |
| Payoff | "What do I make or lose?" | **Consider a trade**, as the headline |
| Duration | "How long will it take?" | **Consider a trade** |
| Wind | "Is momentum with this trade?" | **Consider a trade** |
| Story | "Why would it move?" | Not worked on. The Financials tab stays as it is |

Decided against for now: reach, noise, path and gap evidence; the user's own
trading record; event risk (no earnings-date source was found in the backend).

---

## 3. The screens

Two tabs, **Today** and **Plans**, and an Account button at the top right.

### 3.1 Today

Top to bottom:

1. **Ask bar.** Opens the chat (§3.2).
2. **Trending on Reddit and X.** A row of tickers and themes; tapping one asks
   about it.
3. **Your stocks today.** A packed block of tiles, one per stock on the user's
   list. Size is how far today's move is from that stock's normal day; colour
   is direction and strength. The block has a fixed height of about a third of
   the first screen, never more than half, however many stocks it holds. It
   shows the six most unusual, with "show all" fitting the rest into the same
   block.
4. **Prices you care about.** Each stock with a level the user set (an entry,
   a give-up price, an alert) as a bar showing how close the price is.
5. **Where money moved.** One row per sector, five weekly blocks from money
   out to money in, and the 5-day return. Tapping a sector opens a one-line
   reading and the stocks changing most in it today, with a mark on any that
   are trending.

**The user's list** is their watchlist plus what the linked broker shows they
hold. Ways to add to it: from the broker, from a screenshot of the iPhone
Stocks list read on the device, or typed. No public way was found for an app
to read the iPhone Stocks watchlist directly; that was a web search, not a
check of Apple's developer documentation.

**A new user with no stocks** sees the same tile block filled with the
largest companies by market value, until they add their own (decided
2026-12-05). **Ticker search** sits in Today's header; that placement is the
planning session's default, not something Jimmy chose.

**The trending row waits.** Its data source is in the backlog (decided
2026-12-05), so Today ships without it and the chat answers from news and
market data only.

### 3.2 Ask

A basic chat that answers from the latest news collected and the market data
in the app. Each answer is a short paragraph, a small picture, and a "What
this used" list naming the news items, post counts and data behind it. The
user can open the stock from the answer. Post counts are presented as
attention, not direction.

### 3.3 Company page

Layout unchanged. The Financials tab is untouched.

**Price tab — signals weighted by horizon.** A Short-term / Long-term switch
at the top. The three signals that matter most for that horizon are large
cards, each with its value, its lean and a marker on a scale. The rest sit
below as background. Tapping a card opens its arithmetic, a chart with the
reference drawn, and "Method and source".

| Horizon | Weighed most | Background |
|---|---|---|
| Short-term | Price against the 20-day average · five-day move · RSI | Price against the 50-day average · three-month momentum · 52-week range |
| Long-term | Price against the 200-day average · 50-day against 200-day · against the market | Three-month momentum · price against the 50-day average · 52-week range |

The 20-day average and the five-day move are new; the app computes the others
today (`TechnicalRead.swift`). The weighting is the planning session's
proposal, shown to Jimmy in the prototype and not argued.

**Trend model:** as today.

**Key levels:** as today, with their purpose stated: prices where the stock
has turned or stalled, against which an entry, a give-up price or a target is
set. Each level says what it is commonly used for.

**Entry points that change:**

| Where | Today | Change |
|---|---|---|
| Bottom bar, main button | "Test a strategy" → template gallery | Becomes **"Consider a trade"** |
| Bottom bar, second button | "Trade" → in-app order ticket | Removed |
| "More on", third row | "Options" → options builder | Removed; call and put are inside the trade screen |
| Under the entry and exit test | "Backtest a strategy…" and "Buy at your broker" | Removed with the test itself, which becomes the trade screen |
| Price tab, last card | "Decide yourself" / "Let a rule decide" | Removed |

### 3.4 Consider a trade

One screen, built to fit without scrolling. Two users, no separate paths:

- **Determined:** reads the payoff and goes to Trade now.
- **Hesitant:** moves a price or the risk and watches the numbers change.

Top to bottom:

1. **Payoff card** (the headline). What is lost if the give-up price is hit
   and what is made at the target, at the user's size. Under it one tag
   (ahead of, about, or behind break-even) and one line with the ratio and the
   odds.
2. **Shares / Call / Put.** Put is how a fall is traded; there is no
   short-selling.
3. **Enter at, Give up at, Target.** Each a box the user can type into, with
   − and + beside it. Prefilled from the key levels.
4. **Risk on this trade.** A slider in its own tinted row, from 0.1% to 5% of
   the account, showing the percentage and the dollars.
5. **Four reference cards**, two by two: **Timing, Odds, Duration, Wind.** Each
   shows a headline number, a line of detail and a small bar. Tapping one
   opens a clip the user can check:
   - Timing: the user's three prices on a ladder with the key levels and the
     price now.
   - Odds: a chart of the most recent winning example with the three prices
     drawn on it, and the last 30 tries as dots.
   - Duration: a histogram of trading days to settle.
   - Wind: the three weighted signals, each marked with or against the trade.
   Each clip ends with how it is worked out and "Method and source".
6. **History bar:** 1M, 3M, 6M, 1Y, 2Y, 3Y. Sets the range the odds and
   duration are drawn from.
7. **Bottom bar:** Watch · Trade now.

If the three prices are in the wrong order, the payoff blanks and a line says
what to fix. With no broker linked, the payoff is per share, no size is shown,
and the risk row is replaced by one line, "Link a broker to size this trade".

**Settled with the builder while planning A3 (2026-12-05).** Each is one
constant or one function, so it is cheap to change:

- **Prefill.** Entry = the price now. Give-up = the nearest key level on the
  losing side between one and three average daily ranges away, else two
  ranges. (The upper bound was added in A3b as a guard. The reviewer first
  blamed this rule for an 18.5% give-up price seen on NVDA; the builder showed
  those prices came from the old entry and exit card, carried in by the
  temporary link that A4 removes.) Target =
  the nearest key level on the winning side at least twice the give-up
  distance, else twice that distance. Mirrored for a put. *This differs from
  the prototype, which put the entry at a key level above the price; see Q9.*
- **Step** for − and +: 0.5% of the price, rounded to a cent.
- **History.** A range means the most recent days: every try in it whose
  outcome is known is counted, the number still open is shown beside the
  count, and the dates the tries run from and to are shown.
- **Time limit.** A try that reaches neither price in 60 trading days is
  counted as reaching neither. Same for both horizons; see Q10.
- **Odds** are the target's share of the tries that reached the target or the
  give-up price, because break-even is defined over those. The share that ran
  out of time is shown beside it as its own number. (Changed after A3, which
  divided by every finished try: on NVDA that read "1%, needs 33%" when 167 of
  240 tries had simply run out of time.) When the entry is not the price now,
  the screen says on how many days it was reached. An entry above the price is
  taken to fill at the entry price.
- **Duration** is the median over tries that reached the target or the give-up
  price.
- **Signed out,** Call and Put say "Sign in to price an option"; Shares works.
- **The bottom bar** arrives in two steps: "Trade now" in A3b, "Watch" in B4.
  A3 reserves its height so the screen still fits when it arrives.

### 3.5 Trade now, Watch, and Plans

- **Trade now:** the order to enter at the broker (buy, limit, stop, target,
  at risk), an "Open <broker>" button, and "I placed it".
- **Watch:** reminders when the stock reaches the entry, then the give-up
  price or the target, or when the weighted signals turn against the trade.
  In-app and by email, during regular market hours.
- **Plans:** reminders waiting ("Needs you") on top and counted on the tab,
  then each trade with its state: watching, in a trade, closed.

---

## 4. Arithmetic and methods

```text
Unusual today        = today's % move ÷ the stock's average daily range (14 days), as a %
Risk budget          = account value × risk %
Shares               = floor(risk budget ÷ |entry − give-up|)
Lose                 = shares × |entry − give-up|
Make                 = shares × |target − entry|
Contracts (option)   = floor(risk budget ÷ (premium × 100)); the premium is the whole risk
Make (option)        = contracts × 100 × max(0, distance past the strike at the target − premium)
Break-even           = give-up distance ÷ (give-up distance + target distance)
Odds                 = tries that reached the target ÷ tries that reached the target or the give-up price
Ran out of time      = tries that reached neither in 60 trading days, shown beside the odds
Duration             = median trading days from entry to either outcome
Wind                 = how many of the three weighted signals lean the way the trade needs
```

Odds and duration come from replaying the user's three prices, as distances
from the price, from every trading day in the chosen range. The app already
does this on the device (`BracketPlan` / `BracketResult` in
`PriceModel.swift`), including the rule that a day touching both prices counts
as a loss, and it already reports the median days.

Methods and their sources, as shown on the explanation cards:

| Term | Source named |
|---|---|
| RSI; average daily range (ATR) | J. Welles Wilder Jr., *New Concepts in Technical Trading Systems* (1978) |
| Money flow | Chaikin Money Flow, developed by Marc Chaikin |
| Risk per trade, break-even against payoff | Van K. Tharp, *Trade Your Way to Financial Freedom* |
| Moving averages, rate of change, 52-week range, against the market | Standard definitions; the 20, 50 and 200-day lengths are convention |
| Odds, duration, timing, wind | Livermore's own calculation; no outside source |

These citations are from the planning session's memory. **Verify each before
it ships in the app.**

---

## 5. Requirements

Each is a behaviour a session can test. ⚑ marks one with an open question.

**Today**
- R1. The tile block shows the user's stocks sized by today's move ÷ normal
  day and coloured by direction; its height is fixed and under half the first
  screen for any number of stocks. ⚑ (empty list)
- R2. Tapping a tile opens that company.
- R3. "Prices you care about" lists each stock with a level the user set, and
  how far the price is from it.
- R4. The sector rows show five weekly money-flow values and the 5-day return,
  with the date the data is from. Tapping a row shows the sector's stocks
  ordered by how unusual today is.
- R5. *(Deferred to the backlog with its data source.)* A trending row shows
  tickers and themes with post counts.
- R5a. With no stocks on the user's list, the tile block shows the largest
  companies by market value, and says that is what it is showing.
- R6. The user's list combines the watchlist and linked-broker holdings, and
  can be added to by typing and from a screenshot.

**Ask**
- R7. An answer names the news items, post counts and data it used.
- R8. An answer can open the company it is about.

**Price tab**
- R9. Switching Short-term / Long-term changes which three signals are large
  and which are background.
- R10. Every signal opens to its arithmetic with the real numbers, a chart
  with the reference drawn, and a method card.

**Consider a trade**
- R11. The payoff shows the loss at the give-up price and the gain at the
  target, at the user's size, and updates when any input changes.
- R12. Entry, give-up and target accept typed values and − / + steps.
- R13. Risk is a slider from 0.1% to 5%; shares or contracts follow it.
- R14. Prices in the wrong order blank the payoff and say what to fix.
- R15. Call and Put size from the same risk budget; if one contract costs
  more than the budget the screen says so.
- R16. Odds and duration are computed from this stock's own prices over the
  chosen range, 1 month to 3 years, and state how many days were tried.
- R17. Each reference card opens a clip showing an example or a picture, its
  arithmetic, and a method card.
- R18. Wind counts the three signals weighted for the horizon chosen on the
  Price tab.
- R19. With no broker linked, payoff is per share and no size is shown.
- R20. The screen fits a standard iPhone without scrolling until a clip is
  opened, with the bottom bar in place.

**Act and review**
- R21. "Trade now" shows the order to enter. No request that places an order
  is sent.
- R22. "Watch" produces one reminder, once, when the entry is reached, and
  after the user records an entry, one at the give-up price or the target.
- R23. A reminder is also produced when two of the three weighted signals
  lean against the trade (decided 2026-12-05).
- R24. Plans lists every trade with its state; waiting reminders are on top
  and counted on the tab.

**Throughout**
- R25. Every term listed in §4 has a method card with meaning, method and
  source.
- R26. The app has two tabs, Today and Plans, and an Account button. The
  template gallery, the Agent tab, the in-app order ticket and strategies
  saved from templates cannot be reached.

---

## 6. Slices

Backend first inside each slice. One PR per row. Every backend PR: tests,
Python 3.9 compatible, the static-import check, and a regenerated
`openapi.json` when an endpoint the app calls changes. Every iOS PR:
`swift test`, `-demo` fixtures that decode through the real decoder, and an
honest "checked against" line in `apps/ios/README.md`.

### Slice A — Consider a trade

Most of this is on the device and builds on code that exists, so it comes
first: it is the heart of the product and the fastest route to something Jimmy
can test.

| PR | Tag | What | Done when |
|---|---|---|---|
| A1 | iOS | Price tab: horizon switch, the two new signals, weighted cards, arithmetic and chart on tap, method cards | R9, R10 pass against production prices; the two new signals match a hand calculation for one symbol |
| A2 | backend | Account value for a linked brokerage account, absent rather than zero without one | A linked account returns a current value; an unlinked user gets none; the trading switch is untouched |
| A2b | iOS | Wire the account value into the app, so a signed-in user with a linked broker gets the risk slider and sizes | A linked sample response sizes the trade; an unlinked user still sees the per-share payoff |
| A3 | iOS | The trade screen: payoff card, Shares / Call / Put, typed inputs, risk slider, four reference cards with clips, history bar to 3 years | R11–R20 pass; odds and duration for one symbol match the existing entry and exit test run by hand on the same prices |
| A3b | iOS | "Trade now" in the trade screen's bottom bar: the order to enter at the broker, with the broker hand-off the app already has. No recording, no backend | R21 passes; a network trace shows no order request; R20 still holds |
| A4 | iOS | Company page entry points (§3.3); the entry and exit test folds into the trade screen; A3's temporary way in is removed | A screenshot comparison shows no other change to the company page |

### Slice B — Watch and Plans

| PR | Tag | What | Done when |
|---|---|---|---|
| B1 | backend | Stored trades (symbol, instrument, three prices, risk, horizon, state, recorded entry) | Create, read, update, list; state changes validated |
| B2 | backend | Monitor: entry, then give-up or target, each firing once, through the existing notice inbox and email | A trade whose entry is crossed in stored bars produces exactly one notice; a second run produces none |
| B3 | backend | The weighted signals computed on the server, matching the device, so the monitor can tell when they turn | Server and device agree for five symbols on the same prices |
| B4 | iOS | "I placed it" recording, Watch, and the Plans tab with "Needs you" | R22–R24 pass; a network trace shows no order request |

**Settled with the builder while planning B4 (2026-12-05).** Until C3 reduces
the app to two tabs, Plans sits at the top of the existing Actions tab: no
sixth tab, and nothing a user has today is removed. A user with no trades sees
that tab almost as it is now. B4 is two PRs: a small read-only route that says
whether reminders are being sent (so the app never promises them while the
monitor is switched off), then the phone. The monitor is turned on by Jimmy
with `TRADE_MONITOR_ENABLED`; until then a saved trade says reminders are not
being sent yet.

**Slice C as built (2026-12-06).** The app is two tabs, Today and Plans, with
an Account button on both (#414). Today holds the tile block, prices you care
about and where money moved, above Markets, the Watchlist and Recently viewed
(#413). The Strategies, Agent and Actions tabs, the template gallery and both
order tickets are unlinked, not deleted. PR #414 lists what a current user can
no longer do in the app and where each is still possible.

### Slice C — Today

| PR | Tag | What | Done when |
|---|---|---|---|
| C1 | backend | For a list of symbols: today's move, average daily range, and the ratio. Sector money flow as five weekly values, and a sector's stocks ordered by that ratio | Values for three symbols and one sector match a hand calculation from stored bars |
| C2 | iOS | Today: tile block, prices you care about, sector rows with drill-down, the user's list from watchlist and holdings, typed and screenshot import | R1–R4, R6 pass |
| C3 | iOS | Two tabs and the Account button; remove the template gallery, Agent tab, Actions tab, order ticket, and strategies saved from templates | R26 passes; the PR lists what a current user can no longer see or do |

### Slice D — Ask and trending

| PR | Tag | What | Done when |
|---|---|---|---|
| D1 | backend | Chat answers grounded in collected news and market data, returning what each answer used | An answer about one symbol cites the items it used; with no model configured the endpoint says so plainly |
| D2 | iOS | Ask screen | R7, R8 pass |

Trending on Reddit and X is not in these slices. It is a backlog item until a
data source is chosen (`docs/PROJECT_BACKLOG.md` §4).

### Slice E — Today, second pass

**Approved by Jimmy on 2026-12-06** from the prototype
(`docs/revamp-prototype/Main.dc.html`, published at
https://claude.ai/artifact/CXHPLCmLEfaJQxMokfz5W5), after he had seen the built
Today screen. His words on the final prototype: "this is what I meant, you can
ask IOS:livermore to deliver it; after everything is pulled together, ensure
data and calculation accuracy."

**What changes on Today.** Order on the screen: Market today, Ask, Your stocks
today, Prices you care about, Where money moved, Recently viewed. The Markets
and Watchlist sections at the bottom go away.

1. **Market today** is first on the screen: a row of short cards that scrolls
   left and right. A card shows only the name, the number and the day's move.
   "Edit", or the last card, opens a search over a catalogue (broad indexes,
   industry indexes such as PHLX Semiconductor, the oil price, gold, a gold
   ETF, and so on); the user shows or hides entries, at least one stays on, and
   the chosen set is kept on the device.
2. **Tapping a card opens a panel under the row** (tap again or "Close" shuts
   it). The panel has:
   - the number, the change and what they refer to;
   - a trend chart with 1D, 1W, 1M, 3M, 6M, YTD, 1Y, 5Y and 10Y;
   - reading a date: sliding across the chart shows the number on that date
     and the change from the start of the range shown;
   - selecting a range: press-and-hold then slide; the read-out shows the two
     dates and the change between them, and "Zoom in to this range" redraws the
     chart on that range; "Reset zoom" returns;
   - Top 3 and Bottom 3 stocks in the index, ranked by their move over the
     range shown, selected or zoomed. No sector section.
3. **Your stocks today** and **Prices you care about** each get an "Add"
   button. Adding a stock from either puts it in both.
4. **Prices you care about** lists every followed stock: rows with a trade or
   a watched price first (the level and the distance to it, as now), then the
   rest (name, month line, price, day's move), three shown with "show all".
   "Add" there takes a stock and a price to watch.

**Requirements.**

- **R27.** A card never names a number it is not: an index level is labelled
  as the index, a fund's price as the fund, a futures price as futures.
- **R28.** The change shown for a range is the last value in the range ÷ the
  first value − 1, on the same instrument as the card. For 1D the first value
  is the previous close. The dashed line is that first value. The last value
  is the latest price when that is newer than the last stored close, marked
  with its time, so the panel's number is the card's number; the stored points
  are never altered, and a gap of more than one session between the last
  stored close and the latest price is stated.
- **R29.** A date read off the chart shows the stored value for that date, on
  a stated basis (actual close, or adjusted, said once in the method card).
  Dates are New York trading dates.
- **R30.** A range the stored history does not cover is not offered as if it
  were: the chart says where the history starts.
- **R31.** Top 3 and Bottom 3 rank only members with a stored price on both
  ends of the range, on one basis, and the panel says how many of how many
  were ranked and through which date. An index without a member list shows no
  stocks and says why.
- **R32.** Inside 1D and 1W a selection changes the index read-out only; the
  stocks stay ranked for the whole day or week, and the label says so (stored
  member prices are daily). **Amended while planning E2 (2026-12-06):** when a
  range ends at the latest price, each member's end is its live quote, so the
  stocks agree with the chart; 1D is the quote's own change on the day. A
  member whose quote is not from the newest session is not ranked. A selection
  that ends on a past date ranks from stored closes.
- **R33.** Nothing here promises a reminder. A watched price is a row that
  shows distance, not an alert.
- **R34.** The watchlist's functions survive the section's removal: add
  (search, screenshot import), remove (swipe a row), open a stock.
- **R35.** Every number on the panel carries its date or time, visible.
- **R36. Loading speed** (Jimmy, 2026-12-06: "let's also be mindful on loading
  speed of each page on app"). Nothing new on Today delays what was there:
  Today's first content appears no later than it does now, and the market row
  fills in beside it. Cards show their last known numbers at once, with their
  time, and refresh behind.
- **R37.** The catalogue is kept on the device and re-read in the background.
  A series is asked for only when its panel or range is opened, is kept for
  the session, and the chart on screen stays until the next one arrives. The
  stocks are asked for when a selection is released, never while the finger
  is moving.
- **R38.** Each new route answers in 0.5 s or less once warm and 2 s or less
  on the first call after a deploy, measured from outside against production,
  ten at a time as well as singly. The 10Y series is 100 KB or less as sent.
  The mover ranking is one query for all members, not one per member.

| PR | Tag | What | Done when |
|---|---|---|---|
| E1 | backend | The catalogue (id, name, kind, instrument, what its number is, whether it has members) and, per entry, the series for each range | Every catalogue entry is priced in production and its series for each offered range matches the stored daily or intraday prices; R27–R30 hold for three entries checked by hand |
| E1b | backend | The daily job keeps the catalogue's index and fund series current (a new scheduled write, so its own PR, after Jimmy has run the backfill) | The day after it deploys, every catalogue series ends on the last completed session |
| E2 | backend | Member lists with their source and date, and the top and bottom movers of an entry between two dates | For one index and two date pairs the six stocks and their moves match a hand calculation from stored prices; R31 holds |
| E3 | iOS | Today's layout: Market today on top with short cards and the search sheet; Markets and Watchlist sections removed; followed stocks and watched prices in Prices you care about; Add on both sections | R27, R33, R34 pass; screenshots before and after, signed in and out, new user and returning user |
| E4 | iOS | The panel: chart, ranges, read-out, select and zoom, Top 3 and Bottom 3 | R28–R32, R35 pass on the simulator against production |

**Defaults, settled without asking Jimmy; each can be changed.**

- A watched price lives on the device, like the watchlist. No backend, no
  reminder. (A reminder would need the monitor and a server record: a later
  decision.)
- The catalogue is a curated list in the backend; search runs on the device
  over it. An entry is added only if production prices it.
- Where production serves an index level, the card shows it; where it does
  not, the card is the tracking fund and is named as the fund.
- On the phone: slide to read a date; press-and-hold then slide to select.
- Order of the plain rows in Prices you care about: most unusual move first.
  Reordering by hand and the Edit button go away. Broker holdings are
  included, as in the tiles. A new user's untouched starter list is not shown.
- The "× a normal day" figure appears on the panel for 1D only, and only where
  `/api/today/moves` returns one for the instrument.

**What production has, read on 2026-12-06.**

| Thing | State |
|---|---|
| Index levels, live | S&P 500 (`^GSPC`), Dow (`^DJI`), Nasdaq Composite (`^IXIC`), Russell 2000 (`^RUT`), VIX (`^VIX`) are served by `/api/live/quotes`. Nasdaq 100 (`^NDX`), `^SOX`, `^BKX`, `^NBI`, `^DJT` return nothing |
| Index levels, daily history | **After the backfill of 2026-12-06:** `^GSPC`, `^DJI`, `^IXIC` each 2,765 rows from 2015-12-07. `^RUT` and `^VIX` the same after the script was fixed to skip a Saturday row and 23 holiday rows. Before it: only `^GSPC`, from 2022-05-23 |
| Funds, daily history | SPY 6,815 rows from 1999-11-01, SOXX from 2001-07-13, GLD from 2004-11-18, USO from 2006-04-10, TLT from 2002-07-26: every range to 10Y is covered. Some series lag: QQQ, DIA, IWM end 2026-12-03, XLE 2026-12-02, IAU 2026-09-09 |
| Intraday | `/api/data/intraday/{symbol}` serves `1d` (5-minute) for indexes and funds. `1w` (30-minute) works for funds and returns 502 for the index symbols |
| Industry funds | SOXX, KBE, XBI, XOP are priced live. **After the backfill:** SOXQ, KBE, KRE, XBI, XOP, IGV, EFA, MDY have their full history and EEM is current. IBB, SMH are not in the catalogue |
| Commodities | Gold futures (`GCUSD`) and GLD are priced live; `GCUSD` has no stored daily history and trades outside stock hours. `CLUSD` returns nothing; USO is priced. `BTCUSD` trades around the clock, which the intraday code does not handle |
| Reading daily prices | `GET /api/data/daily/{symbol}` is **not** read-only: it fetches, tops up and reconciles the symbol as a chart view does. Use `/api/data/status/{symbol}`, `/api/live/quotes` and `/api/data/intraday/{symbol}` for checks |
| "× a normal day" | Missing for MDY, EFA, EEM, IBIT: not enough stored daily prices |
| Member lists | S&P 500 (`SP500_TICKERS`, with 33 dead tickers) and Russell 3000 only. No Dow 30, Nasdaq 100, Russell 2000 or industry lists. The provider's own lists (`/sp500-constituent`, `/nasdaq-constituent`, `/dowjones-constituent`) return 402 on our plan (asked 2026-12-06) |
| Member prices | Stored daily prices lag for most large stocks (issue 33): 264 of 410 read were two sessions behind |
| Bulk quotes | Not available on either plan (asked with the key, 2026-12-06): FMP's path batch is 404, its comma-separated query returns nothing, `/batch-quote` is 402; Alpha Vantage's bulk quotes say the key is not entitled. Every quote is one call per symbol |

**Corrected on 2026-12-06 by the builder's own read.** The first version of
this table said the funds had 4,257 rows from 2010; that was the planning
session's `start=2010-01-01` filter, not the stored depth. The planning session
had also used `/api/data/daily` as if it were a read: at 18:13 and 18:24 UTC it
caused SOXX, GLD and USO to be fetched and reconciled, 5,987 `BTCUSD` rows to
be stored, and failed fetches to be logged for `^DJI`, `^IXIC`, `^RUT`, `^VIX`
and `GCUSD`. Jimmy was told the same day.

**Settled with the builder while planning E1 (2026-12-06).** Indexes are shown
at their level; funds at the close as traded, adjusted for splits only,
dividends not added back. Shown by default: S&P 500, Nasdaq Composite, Dow,
Russell 2000. YTD starts at the last close of the previous year. A range the
stored history does not reach returns no points and says where history starts.

**The backfill.** The builder prepares the script on the pattern of
`apps/api/scripts/backfill_gspc.py`; until it has run, R30 applies. On
2026-12-06 Jimmy handed the run to the planning session: "you take over
backfill and merge as well, as long as you can confirm data quality and
calculation accuracy". It runs the dry run first and writes only when these
hold, one symbol first and then the rest:

- per symbol, the provider's rows have no duplicate or out-of-order dates, no
  unexplained gap of more than four sessions, no close at or below zero, and
  every close inside the day's low and high;
- large one-day moves (over 20% for an index, 40% for a fund) are each
  explained;
- where rows are already stored (`^GSPC`), the overlap agrees;
- three dates per symbol agree with a published close from a named outside
  source;
- the database has room (trap 10).

After writing: stored counts and date ranges read back through
`/api/data/status`, the series route returns the same values, and a second
run inserts nothing. It needs Jimmy to sign the Railway command-line tool in
once (`railway login`); the planning session cannot sign in for him.

**E2 as planned (2026-12-06).** Top 3 and Bottom 3 ship for the S&P 500 card
only, on Livermore's large-company list, named as that. Every other card says
why it has no stocks. More lists need a source Jimmy chooses: the fund
issuers' published holdings (free, a dated snapshot refreshed by hand, and
exactly right for a fund's own card) or a paid provider plan.

**Only Jimmy can do.** Decide a paid data source if he wants industry index
levels rather than their funds. Decide the daily price refresh (issue 33),
which the stock ranking depends on.

**Who merges Slice E.** On 2026-12-06 Jimmy told the planning session: "you
can merge the Slice E PRs". It reviews and merges E1, E1b, E2, E3 and E4 as it
did rows A to D, and tells Jimmy before merging E1b, which starts a scheduled
write. The authority covers Slice E only. The Bitcoin rows stored by the
planning session's mistaken read stay, at his word.

**Speed today, as the line to hold** (production, 2026-12-06, three calls
each, from this Mac; `/health` alone takes 0.16 to 0.25 s):

| Request | Time |
|---|---|
| `/api/today/moves`, 10 symbols | 0.19 to 0.36 s |
| `/api/today/sectors` | 0.18 to 0.24 s |
| `/api/today/largest` | 0.22 to 0.38 s |
| `/api/live/quotes`, 4 index symbols | 0.16 to 0.32 s |
| `/api/data/intraday/^GSPC?range=1d` | 0.17 to 0.26 s |
| `/api/today/sectors/XLK/stocks` | 0.94 s first, then 0.21 s |

Every backend PR in this slice reports the same measurement for its routes,
and every iOS PR the time from launch to Today's first content and from a tap
to the chart, before and after.

**After E4: the accuracy pass (done 2026-12-06; results in
`agent-system/REVAMP_BUILD_WATCH.md`, "Slice E, delivery").** The planning session also times every page of
the app (Today, the panel and each range, a company page first and second
time, Consider a trade, Plans, Ask) and reports the table. It recomputes, against
production and independently of the builder's code: each card's number and
move; the change for every range on three entries; five dates read off a chart
against the stored series; a selected range's change; and Top 3 and Bottom 3
for one index over three ranges, from the stored member prices. It reports what
matched, what did not, and what could not be checked.

**Order: A → B → C → D → E.** A to D are merged. E is merged too (2026-12-06):
E1 #417, E1b #418, E2 #420 with #421 and #423, E3 #424, E4 #426, and the fixes
#425 and #427. One part of E4 ships switched off: Top 3 and Bottom 3, until
Jimmy chooses how the ranking gets its prices (see "Bulk quotes" above).

**Who builds:** the "IOS: Livermore" session carries every row, backend and
iOS, one PR at a time and in this order: A2, A2b, B1, B2, B3, B4, C1, C2, C3,
D1, D2. (A1, A3, A3b and A4 are merged.) The first plan gave backend rows to a
separate session; none was available, and one writer for both sides removes
the hand-off. For each backend row the builder sends its plan to the planning
session first. The planning session owns this file, gives the go-ahead,
reviews and merges; it does not implement.

**Production.** Backend merges deploy. A2 is read-only. B1 adds a table and B2
adds a scheduled job that writes notices and sends email: the planning session
reviews those and tells Jimmy before merging them. The job ships switched off.

---

### Slice F — Polish pass on the iOS app (asked 2026-12-06)

Jimmy, 2026-12-06, after Slice E merged: "let's leverage uiuxpromax skill to
polish the overall UI/UX interface as well, can hand over to IOS:Livermore."

**What it is.** One pass over every screen a user can reach, with the repo's
`ui-ux-pro-max` skill (`.claude/skills/ui-ux-pro-max`, which has a SwiftUI
set) as the checklist. It is polish: how the screens look, read and respond.
It is not a redesign.

**Screens in scope:** Today; the Market today search sheet and trend panel;
the Add sheets; the company page (Financials, Price, and the rows under More);
Consider a trade; Plans; Ask; Account and sign-in. **Not in scope:** the
unlinked screens (Strategies, Agent, Actions, the order tickets), the website,
and anything in `apps/api`.

**What must not change (the line between polish and redesign):**

- **R39.** No screen gains, loses or reorders a section; no navigation path
  changes; no function is added or removed. `TwoTabsTests` stays as it is.
- **R40.** No number, date, label of what a number is, or method text changes
  meaning. R1 to R38 still hold. Wording changes only to fix truncation or an
  unclear control label, and each one is listed in the PR.
- **R41.** No backend change and no new request from any screen. Launch to
  Today's first content and tap to chart are no slower than before (R36).
- **R42.** The skill's advice is input, not authority. Where it conflicts with
  this plan or Jimmy's standards (facts not assumptions, every date visible,
  keep the existing layout), the plan wins. Its web-only rules do not apply.

**Two kinds of finding, handled differently:**

1. **Measurable defects, fixed without asking.** Text contrast under 4.5:1;
   touch targets under 44 points; text that truncates or overlaps at the
   largest text size; controls and charts with no VoiceOver label; content
   that jumps when data arrives (no reserved space or placeholder); motion
   that ignores Reduce Motion; anything unreadable in dark mode; inconsistent
   spacing, corner radius or type size between screens for the same kind of
   element; colours or sizes written inline instead of taken from
   `LivermoreUI/Design`.
2. **Taste: palette, typeface, card style, icon set, density.** The builder
   proposes **one** direction and shows it as before and after on three
   screens only (Today, the trend panel, the company page), light and dark.
   Jimmy looks before it spreads to the rest of the app. He steers by reacting
   to screens, one round at a time.

**R43.** Every PR carries before and after screenshots of each screen it
touches: light, dark, and the largest text size, on the iPhone 17e simulator.

**R44.** Up and down keep one meaning and one colour pair everywhere, and no
state is told by colour alone (the ▲ and ▼ stay).

| Row | Side | What | Done when |
|---|---|---|---|
| F0 | docs | The audit: each screen in scope, screenshots as it is today, findings sorted into the two kinds above with the skill rule each comes from; plus the one proposed direction for taste, as mock-ups or a branch build of the three screens | The planning session has checked the findings against its own simulator and Jimmy has seen the three before/after screens |
| F1 | iOS | Measurable defects on Today, the search sheet, the trend panel and the Add sheets | R39 to R44 pass; the audit's kind-1 findings for these screens are closed or listed as left, with the reason |
| F2 | iOS | The same for the company page and Consider a trade | As F1 |
| F3 | iOS | The same for Plans, Ask, Account and sign-in | As F1 |
| F4 | iOS | The taste direction Jimmy picked, applied through `LivermoreUI/Design` across the app | Jimmy has said which direction; R39 to R44 pass |

F1 to F3 do not wait for F4's answer. F4 does not start before Jimmy has
looked.

**Jimmy's answer on the look (2026-12-06): "apply Ledger across the app."**
Ledger is the one direction the audit proposed
(`docs/ios-polish/F0_AUDIT.md`, "Kind 2"): section headers as small-capital
bylines; a change as coloured ▲/▼ text without the tinted capsule; every card
on the app's own surface in dark mode; the panel chart with the company
chart's area fill. No layout change, no new colour, no wording change.

**Slice F is merged (2026-12-06):** F0 #428, F1a #429, F1b #430, F4 #431,
F1c #432, F2 #433, F3 #434. Not done: a live VoiceOver pass. The record is
`agent-system/REVAMP_BUILD_WATCH.md`, "Slice F, delivery".

**Order as it was built:** F1b (Today's screens), then F4, then F2 and F3, so the
last two rows are built on the final look. F1 was split into F1a (design
level, merged as #429) and F1b. F4 also finishes the dark-mode card colour on
Account and Brokerage, which F3 would otherwise have done.

**Not taken up:** a "1M" label beside the line in Prices you care about (the
line covers a month, the percentage a day). It stays unbuilt.

**F1c, added 2026-12-06 at Jimmy's word ("Yes, show the date").** Found while
reviewing F1b: in "Where money moved" each sector has its own date, the footer
prints the newest of them, and a row prints its five-day figure with no date.
When one sector fund's stored prices are behind, its row shows a figure for an
older week under a footer naming a later day (Energy read +5.3% for the five
sessions to Dec 2 under "through Friday, Dec 4"; the right figure was +2.0%).

- **R45.** A sector row whose date is earlier than the newest date in the
  footer shows its own date beside its figure, and says it to VoiceOver; so
  does the sector sheet. Rows that are current show nothing extra. No backend
  change.

This is the one wording addition in Slice F that is not a fix for truncation
or an unclear control label; Jimmy approved it by name. Its own small PR.

**Defaults used in place of questions:** the iOS app only; structure and
function frozen; the app's present colours and type stay unless the audit
shows a failure or Jimmy picks the proposed direction; one PR per row, each
based on `main`.

**Who merges:** the planning session reviews each PR (diff, tests, its own
simulator) and merges it (Jimmy, 2026-12-06, asked whether it should merge the
polish PRs: "You merge them"). That covers Slice F's PRs (F0 to F4) and
nothing else: not PR #399, not other work. F4 still does not start until
Jimmy has looked at the three before/after screens.

### Slice G — Your trading: behaviour and performance on the phone (asked 2026-12-11)

Jimmy, 2026-12-11: "I would like to integrate a functionality that analyze
trading behaviors and summarize performance, you can reference what I have
done on website, then propose a plan for mobile." On the plan: "yes start
building all G1/G2/G3, no need to ask, IOS: Livermore build, you approve and
merge."

**What the website already does, and where.** All of it is arithmetic on the
user's own broker record; no route here calls a language model.

| Website | Route | What it gives |
|---|---|---|
| "How you actually trade" (`trading-behavior-panel.tsx`, shown in the portfolio upload step, last 12 months) | `GET /api/snaptrade/behavior?start_date=&end_date=` | Realised profit and loss, closed trades, wins and losses, average win and loss and their ratio, median and average hold, hold for winners and for losers, by-stock lists, what was left out, and the "worth changing" ceiling (exits, fees, fill prices) |
| "Did I buy and sell at the right time?" (`mirror-when-section.tsx`) | `GET /api/mirror/timing` (no dates; saved one hour per user; 30 reads an hour) | The costliest habits with the trades behind each, how far trades went against the user, share of positions measured; also setups, markout profiles and the exit-plan card |
| Your account (`/account/brokerage`) | `GET /api/snaptrade/performance`, `GET /api/snaptrade/balance-history` | The broker's own return figures and account value over time. Both return rows with no declared fields; the page tries several field names |

**What the phone has.** Account → Brokerage: holdings and account value.
Nothing on behaviour or performance. `openapi.json` in the app already holds
all four routes, so G1 and G2 need no backend change.

**The screen.** "Your trading", pushed on the Plans tab's stack from one row at
the top of Plans. One column, in this order: the record (G1), the broker's own
figures (G3), worth changing and timing (G2), what was left out (G1).

**Requirements.**

- **R46.** Every figure on the screen is one the backend returned. The app
  computes no profit, rate, average or return of its own; it formats.
- **R47.** Win rate never shows without the average win and average loss in
  the same block. The sentence comparing them shows whenever the ratio exists.
- **R48.** "Winners held / losers held" shows only when `holds_losers_longer`
  is not null. The words describe what happened; no advice, no score, no
  prediction anywhere on the screen.
- **R49.** What was left out is always on screen, never collapsed: stocks
  excluded and why, "N of M stocks", sales with no cost basis and their
  symbols, lots still open, splits accounted for, fees paid.
- **R50.** Every block names its dates. The record carries the range asked for
  and the first and last trade dates returned. The exit figure carries its
  "priced at" date. The timing block carries its own dates from `coverage`,
  and says that it covers the whole record the broker gave, not the range
  picked above it.
- **R51.** Every counterfactual figure says it is one, in the sentence beside
  it and not in a footnote: the ceiling ("a ceiling, not an expectation"), the
  exit figure (both sides when both exist: sold early, sold well), each
  habit's dollars. A ceiling of zero or less shows no headline figure.
- **R52.** Every timing figure carries its count, and the block says "measured
  on N of M closed positions across K stocks".
- **R53.** Return figures are the broker's, labelled as the broker's, with the
  sentence saying Livermore does not see deposits and withdrawals. The app
  shows no return of its own.
- **R54.** Opening Plans sends no new request. The row reads nothing until the
  screen has been opened; after that it shows the realised figure and its
  dates from memory for this visit. Memory is cleared at sign-out. Each block
  loads alone, in the page's shape, and fails alone with its own line and a
  retry.
- **R55.** Every state has its own plain line: signed out; no broker linked
  (opens the link screen); no trades in the range; bought but nothing closed
  in the range; the broker could not be read (502/503); too many reads (429).
- **R56.** Up and down keep the app's one colour pair and always carry a sign
  (R44). Money and percentages go through `Fmt` and `PercentText`.
- **R57.** The sample account (`-demo`) answers all four routes from fixtures
  shaped like the real answers, with launch arguments for the states in R55.
  Nothing on this screen places an order, saves a rule or writes anything.

| Row | Side | What | Done when |
|---|---|---|---|
| G1 | iOS | The row on Plans; the screen; the range picker (1M, 6M, 1Y; 1Y first); the record block (realised, closed trades, win rate with wins and losses, median hold; the win-against-loss sentence; winners and losers held; traded most; made and lost the most); what was left out | R46 to R50 and R54 to R57 pass for these blocks; tests decode the fixtures through the generated client and pin R47, R48 and R55; strips light, dark and largest text |
| G2 | iOS | Worth changing (the ceiling and its parts; exits both sides with the priced-at date; fills with "N of M fills") and timing (the two costliest habits with up to five trades each and column headers that name the number; how far trades went against the user, with counts and the same-day note; the measured share) | R50 to R52 pass; tests pin: no headline at a ceiling of zero, the net shown as two numbers only when both sides exist, a habit with no trades draws no table; strips as G1 |
| G3 | API then iOS | Declared fields for `/performance` and `/balance-history`, taken from the SnapTrade SDK's own types and an existing in-repo read, not guessed; `openapi.json` refreshed with the script; then the broker's return figures per account and account value over time on the screen | R53 passes; backend test on the declared shape; the website's page still renders (its `pick()` keeps working); strips as G1 |

G1 first; G2 and G3 in either order after it. One PR per row, each based on
`main`; G3 may be two PRs (API, then iOS).

**Left out of this pass, on purpose:** the exit-plan card (it creates a rule
and a strategy, and strategies are unlinked on the phone); the setup table and
its "Save a rule"; the markout profiles and box plots; a written summary from
a language model (the website has none); any change to what the two analysis
routes compute.

**Not known, to be measured by the builder and reported:** how long
`/api/snaptrade/behavior` takes. It asks the broker on every call, in pages,
and saves nothing. If a first open is slow on the builder's measure, a saved
answer for an hour (as `/api/mirror/timing` has) is proposed as its own
backend PR; it is not built without being reported first.

**Not checked by anyone:** the phone signed in to a real linked account. The
website's figures were checked against Jimmy's account in September 2026.

**Defaults used in place of questions:** the entry is a row on Plans, not a
third tab; the row shows figures only after the screen has been read once
(R54), so Plans never waits on a broker; 1Y is the first range, to match the
website's 12 months; no tier gate, as on the website today.

**Who merges:** the planning session reviews each PR (diff, tests, its own
simulator) and merges it (Jimmy, 2026-12-11: "IOS: Livermore build, you
approve and merge"). That covers Slice G's PRs and nothing else: not PR #399,
not other work.

**Slice G is merged (2026-12-11):** G1 #436, G2 #437, G3a #438 (backend,
deployed), G3b #439. The planning session's merge authority for Slice G ended
with #439. What changed against this plan while building:

- G3's "small backend change" became a fix: `/balance-history` read a key the
  broker's SDK does not send and returned nothing for every account;
  `/performance` rows are `{timeframe, return_percent, created_date}` with
  `return_percent` in percent units. Both now have declared responses.
- The record gained two states the plan did not list: sales with no buys in
  the range, and buys with earlier sales.
- The ceiling shows a headline only when a counterfactual part (exits or buy
  fills) is above zero; a fees-only range shows no headline. Its three parts
  are listed and add to it.
- Opening the screen sends four requests at once (`/behavior`, `/mirror/timing`,
  `/performance`, `/balance-history`), each once per visit; Plans sends none.

**Not verified by anyone:** the screen against a real linked account, and how
long `/api/snaptrade/behavior` takes. The record is
`agent-system/REVAMP_BUILD_WATCH.md`, "Slice G".

### Slice H — Your trading, second pass: every trade counted, and what to change (asked 2026-12-11)

Jimmy used "Your trading" signed in on 2026-12-11 at 5:06pm PST and asked for
two things: the analysis "more clear, well organized and action intended", and
"some buy and sale record was not kept or included in the analysis". He agreed
to this slice the same evening ("Yes, build Slice H").

**What is wrong today** (read in the code on main `dc43486`; the evidence is in
`agent-system/REVAMP_BUILD_WATCH.md`, "first real use"):

| # | Where a buy or a sale falls out | Shown to the user today |
|---|---|---|
| 1 | The range is sent to the broker, so purchases before it are never fetched and a sale of older shares has nothing to match | Yes, as "opened before this range" |
| 2 | Option trades: the contract and the open/close marker are dropped; expirations, assignments and exercises are ignored | No |
| 3 | Shares that arrived without a buy: dividend reinvestment, transfer in, assigned stock | No |
| 4 | Short sales: the sale is left out and the covering buy stays open for ever | No |
| 5 | Nothing is stored; the broker's feed is refreshed once a day | No |
| 6 | One of several accounts failing | No |
| 7 | A row with no price or no units | No |

The broker also refused his return figures and account value (403). Account
value history is "experimental, disabled by default" in the broker SDK's own
description; why return figures were refused is not known. The phone received
an empty list and could not say "refused".

#### Requirements

Slice G's R46 to R57 stay, with one change: **R48 is relaxed.** It read "no
advice, score or prediction". It now reads: no score and no prediction; an
action is allowed only as R62 defines it.

| # | Requirement |
|---|---|
| R58 | **Every buy and sale the broker sent has exactly one status**: counted, still open, or left out with one reason from a closed list. The statuses add up to the number read. Nothing is skipped without a count. |
| R59 | **The range chooses what is reported, never what is matched.** A sale is matched against the whole history the broker gives. A sale is "bought before your broker's history starts" only when that is true. |
| R60 | **An option contract is its own instrument.** It is never matched against shares of the stock under it, in either direction. Its dollars use the contract multiplier. |
| R61 | **The screen leads with the answer**: the dates, the realised result, how many trades it rests on, and how many buys and sales were left out. Detail comes after and is collapsed. |
| R62 | **An action is one step that exists in the app, attached to one measured habit.** It shows the count, the dollars and the trades behind the habit. It is never a prediction, a score or a target return. A habit with no step in the app shows no action. At most three items, ordered by dollars; fewer when fewer are material; none is padded in. |
| R63 | **A refusal is said as a refusal.** An account that could not be read, or a figure the broker refused, is named on screen. An empty answer is never shown for a failed read. |
| R64 | **The screen says when the record was read and where it starts**: the time of the read, the first date in the broker's history, and that the broker refreshes its feed once a day. |
| R65 | **Speed.** Switching range sends no new request to the broker within the hour. The answer block does not wait for timing. |

#### H1 — backend: count every trade

**H1a, the reading (one PR; changes numbers on the website's panel too, see below).**

- **Whole history, read once, kept an hour.** One per-user store of the
  broker's activities, in process, following the `_CACHE` pattern in
  `routes/mirror.py` (TTL one hour, bounded). `/api/snaptrade/behavior`,
  `/api/mirror/timing` and the new routes below read from it. It is dropped
  when the user links or unlinks a broker. The response carries `fetched_at`.
- **`/api/snaptrade/behavior` keeps `start_date` and `end_date`**, and they now
  mean: report the round trips whose closing trade falls in the range, the
  buys and sales dated in the range, and the exit and fill measurements on the
  range's trades. Matching always runs over the whole history.
- **`BrokerActivity` carries the option fields**: the contract's ticker,
  call or put, strike, expiry, the underlying's symbol, `is_mini_option`, and
  the row's `option_type` (open or close). The instrument key for matching is
  the contract's ticker when the row has an option symbol, else the stock
  symbol. This holds whichever way the broker fills `symbol` on an option row.
- **Multiplier**: 100 per contract, 10 for a mini option.
- **Long and short.** `SELL_TO_OPEN` and `SELL_SHORT` open a short lot;
  `BUY_TO_CLOSE` and `BUY_TO_COVER` close it, oldest first, same account.
  A plain stock sale with no open lot is not assumed to be a short: it is
  "bought before your broker's history starts".
- **Expiry** closes the open lots of that contract at a price of zero, long or
  short. **Exercise and assignment** close the option lot with no round trip
  and the reason `exercised_or_assigned`; the premium is not moved into the
  shares' cost.
- **Dividend reinvestment (`REI`)** with a price and units is a purchase.
  **Shares that arrive with no price** (transfer in, stock dividend) open a lot
  with no cost; a sale that draws on it is left out with `transfer_no_basis`.
- **Timing covers shares only.** Option rows are left out of `/mirror/timing`
  and counted in its coverage.
- **A new `coverage` block on the behaviour answer**: trades read, counted,
  still open, left out per reason, accounts that could not be read,
  `history_start` (first date in the broker's history), `fetched_at`.
- **Reasons, closed list**: `before_history`, `no_price`, `no_units`,
  `no_date`, `split_unreconciled`, `transfer_no_basis`, `transferred_out`,
  `exercised_or_assigned`, `expired_no_record`, `unknown_instrument`.
- **Settled with the builder before H1a (2026-12-11):**
  - Shares transferred out are `transferred_out`, with the purchases they use
    up; direction comes from the sign of `units` only.
  - A partly matched sale is counted, carries `units_matched`, and adds to a
    `partly_matched` count; its result covers the matched units only.
  - "Trades read" counts buys, sales, option expiry, exercise and assignment
    rows, reinvested dividends and share transfers. Cash rows are counted
    apart (`other_rows`).
  - An undated closing row is `no_date` and adds to no range's result. An
    undated buy is matched first, as before.
  - An option sale with no open lot and no open/close marker is read as
    opening a short, and counted in `side_inferred` so the guess is visible.
  - An option lot still open after its contract's expiry date, with no closing
    row from the broker, is `expired_no_record`: not counted, and not closed
    at zero on a guess.
  - The hour's store is dropped on POST `/connect`, and on `/status` when the
    account count differs from the one it read.
- **One log line per fresh read, shapes and counts only**: per account, how
  many rows of each `type`, how many carry `option_symbol`, how many carry
  `symbol`, how many carry both, how many `option_type` of each kind, the
  first and last date. No symbols, no amounts, no account numbers. This is
  how the option handling gets checked against Jimmy's real rows.
- **Phase timings in the log** for `/mirror/timing`: broker read, analysis.

**H1b, two new routes (one PR; additive, the website's routes are untouched).**

- `GET /api/snaptrade/trades?start_date&end_date`: each buy, sale and option
  event in the range with its date, account, instrument (and the contract's
  parts for an option), side, units, price, fee, status, reason, units
  matched, and the realised result on a counted closing row. Read from the
  hour's store; no broker call of its own within the hour.
- `GET /api/snaptrade/broker-figures`: the returns and the account values in
  one answer, plus `refused`: per account and per figure, the status the
  broker gave. The existing `/performance` and `/balance-history` keep their
  shape for the website.

**Tests H1 must add** (hand-built ledgers, no broker): a sale in the range of
shares bought before it is counted; an option bought and sold at ×100; an
option that expires is a loss of its premium; a short option; a short stock
sale and its cover; a reinvested dividend; a transfer with no cost; an option
row never matches shares, with `symbol` empty and with `symbol` set to the
underlying; one account failing is named; **the statuses add up to the rows
read** as an invariant on every fixture. An existing test that pins the old
range behaviour is changed openly, in its docstring and in the commit.

**Effect on the website, stated plainly:** the trading panel calls
`/api/snaptrade/behavior` with a twelve-month range. Its numbers will change
to the corrected ones (older purchases matched, options no longer mixed with
shares). No website file changes in this slice.

#### H2 — the phone: answer first, then what to change

The screen, top to bottom:

1. **Range**: 1M, 6M, 1Y. Opens on 1Y.
2. **The answer**: the two dates; realised profit and loss; how many closed
   trades; win rate with average win and average loss beside it (R47); then
   one line, "214 buys and sales read from your broker, 6 left out", which
   opens the list at the ones left out. Under it, small: "Read at 5:06pm.
   Your broker's history starts Mar 3, 2024. Today's trades can be a day
   late: the broker refreshes once a day."
3. **What to change** (R62): up to three items. Each has a title that states
   the measured fact, the count, the dollars with its label when it is a
   what-if (R51), the dates, a row that opens the trades behind it, and one
   action row. Items come from what the backend already marks as material:
   the exit gap (`exit_rule`), buy fills (`entry_timing`), and the timing
   habits that carry dollars. When nothing is material: one line saying so
   and what was measured. Items from timing arrive after the rest and are
   added below; nothing already on screen moves.
4. **Every trade**: a row that opens the list. The list loads on tap, has
   All and Left out, and each row reads date, bought or sold, instrument,
   units, price, and its status in words.
5. **Details, collapsed**: the record in full; timing; your broker's figures;
   what was left out, by reason with counts.

**H2a (one PR):** the answer block, the coverage line, the read-time line, the
trade list, left out by reason, broker's figures from the new route with
refusals in words, sample-account fixtures for all of it (R57).
**H2b (one PR):** what to change, the collapsed details, the default range.

**What an action is, settled with the builder (2026-12-11).** Three items at
most, one per price:

| Item | Habits behind it | The step |
|---|---|---|
| Target | exit gap, `premature_exit`, `giveback` | Set a target before you buy, so the sale is decided in advance |
| Give-up price | `panic_exit` | Set a give-up price before you buy, so a sale after a fall is one you planned |
| Entry price | buy fills, `early_entry`, `chased` | Choose your entry price before you buy |

- An item shows when at least one of its habits is material. Each material
  habit is its own fact with its count, its dollars and its what-if label.
  Dollars inside an item are never added: the habits measure overlapping
  trades.
- **Livermore never chooses the stock.** The builder's first proposal opened
  the trade screen for the stock that rose most after he sold it; that is a
  suggestion to trade that stock and was refused.
- **In H2b the step is one sentence and no tappable row**, e.g. "When you next
  consider a trade, the Target field is where the sale gets decided." Two
  facts found by the builder (2026-12-11) rule out a row today: a kept trade
  cannot lack a target, give-up or entry price (`trade_plans` has all three
  `nullable=False`), so "3 of your 5 kept trades have no target" would always
  be zero; and the trade screen reads as a purchase, with nothing on it for a
  stock already held. A row that opens Plans as a stand-in is not allowed.
- **Proposed to Jimmy as H3, not agreed:** let the trade screen put a target
  and a give-up price on a stock he already holds. Then the Target and
  Give-up items get a real count ("5 of your 7 holdings have no kept trade")
  and a row that opens it.
- The symbols behind a habit appear as evidence and may open the company
  page.
- Nothing about reminders unless `/api/trades/reminders` says they are sent.
- Holding losers longer, win rate and fees get no action.
- An item on screen keeps its place when timing arrives and gains its lines
  in place; a new item is added below.
- **A timing habit is offered only with three or more trades** (default set
  in review of #443, 2026-12-11). The backend drops a timing habit only under
  $1 and has no materiality mark for it; one or two trades are not a habit.
  Below three it stays in the Timing detail.
- The collapsed detail that holds the ceiling is headed "The most it could
  come to", so it does not read as a second "What to change".

#### H4 — polish pass on "Your trading" (asked 2026-12-11)

Jimmy, 2026-12-11, while H2b was in review: "you should also apply
ui-ux-promax skill on this page once finished to polish it".

One pass over "Your trading" after H2b merges, with the repo's
`ui-ux-pro-max` skill (`.claude/skills/ui-ux-pro-max`, SwiftUI set) as the
checklist, **under Slice F's rules R39 to R44** (polish, not redesign; no
number, date or label changes meaning; no backend change and no new request;
the skill is input, not authority; before and after screenshots in light,
dark and the largest text size; up and down keep one colour pair).

- **Screens:** the "Your trading" row on Plans; the screen itself (answer,
  "What to change", "Every trade in this range", the five collapsed details
  and each one opened); the trade list (All, Left out, the views behind a
  habit); the states (loading, no broker linked, nothing closed, sales only,
  broker unreadable, refused figures, an unread account, nothing material,
  timing still loading).
- **Kind 1, fixed without asking:** contrast under 4.5:1; touch targets under
  44 points; truncation or overlap at the largest text size; controls and
  charts with no VoiceOver label; content that jumps when timing or the
  figures arrive; motion that ignores Reduce Motion; anything unreadable in
  dark mode; spacing, radius or type size that differs from the same kind of
  element elsewhere; colours or sizes written inline instead of taken from
  `LivermoreUI/Design`.
- **Kind 2, taste:** none to choose. The "Ledger" look was picked in Slice F;
  this page is brought in line with it and no new direction is proposed.
- **Also in scope, because it is how the page reads:** the hierarchy inside
  an item of "What to change" (fact, count and dollars, what-if, dates,
  evidence row, step) so the fact and its dollars are what the eye lands on.
  Order and words stay as merged; wording changes only for truncation or an
  unclear control label, each listed in the PR.
- **One PR**, base main, with the audit as a table in the PR body: finding,
  the skill rule it comes from, fixed or left with the reason.

#### H3 — a target and a give-up price on a stock already held (agreed 2026-12-11)

Jimmy, 2026-12-11, after Slice H closed: "yes, build H3". It gives "What to
change" the control it lacks: the Target and Give-up items get a real count
and a row that leads to setting those two prices on a holding.

**What is true in the code today (main `bd16ef0`):**

- A kept trade (`trade_plans`) needs `entry`, `give_up` and `target`, all
  `nullable=False`, and `order_problem()` requires give-up < entry < target
  for shares, on create and on every later move of a price
  (`schemas/trade_plans.py`, `routes/trade_plans.py`).
- A trade can already be created in the state `in_trade` with
  `entered_price` ("Trade now → I placed it").
- For a holding the rule is wrong: shares bought at $100 and now at $150 may
  rightly take a give-up price of $140, which is above the cost.
- Who reads `entry`: the monitor's entry reminder (watching only), the
  reminder e-mail ("entered at $…"), and the views. The website calls none of
  `/api/trades`.
- A user may have 50 open or watched trades at most.
- The trade screen (ConsiderTradeView) has "Enter at", "Watch" and "Trade
  now"; nothing on it means "I already hold this".

**Requirements**

| # | Requirement |
|---|---|
| R66 | **A holding is kept as a holding, and reads as one everywhere.** Its kept trade is marked as coming from a holding; no screen, reminder or e-mail calls its cost a planned entry or says "entering at". |
| R67 | **The two prices are judged against the price now, not the cost.** Give-up below the price now, target above it; the give-up may be above the cost. The same rule holds when a price is moved later. |
| R68 | **What the broker said is shown as the broker's, with its time**: shares held and average cost. When the broker gives no cost, the screen says so and shows no gain or loss on cost. |
| R69 | **The screen is not a purchase.** No "Enter at", no "Watch", no "Trade now", no way out to the broker to buy. One action: keep the two prices. |
| R70 | **Livermore still chooses no stock.** The row states a count and opens the user's own holdings that have no kept trade; he picks. |
| R71 | **The count is exact about what it counts**: share holdings at the broker (no options, no cash) with no open kept trade in the same stock. It shows only when both lists are known; a failed read shows no count. |
| R72 | **No promise of a reminder** unless `/api/trades/reminders` says they are being sent. |
| R73 | **Speed.** The answer block and the items do not wait for the holdings. Plans still sends no new request. |

**H3a, backend (one PR).** An additive, nullable column on `trade_plans`
marking where the trade came from (a considered trade, or a holding), with
its migration. For a holding: created `in_trade`; `entered_price` is the
broker's average cost, or null when the broker gave none; `quantity` is the
shares held; the order rule is R67 on create and on move; the reminder e-mail
and any text built from `entry` follow R66. The builder says in the PR what
`entry` holds for a holding and names every reader it checked. `openapi.json`
regenerated with the script. Tests: a give-up above cost is accepted for a
holding and still refused for a considered trade; a move keeps R67; no cost
from the broker; the 50-trade limit still applies; an existing considered
trade reads exactly as before.

**Settled with the builder before H3a (2026-12-11):**

- The column is `origin`, `considered` or `holding`; an empty value reads as
  considered, so every existing row is unchanged.
- For a holding, `entry` holds **the price now when the two prices are set**,
  and moves to the price now each time one of them is moved (the phone sends
  `price_now` with the move). So give-up < `entry` < target stays true for
  every stored row, and for a holding that rule is R67. The cost lives in
  `entered_price` and may be empty. `price_at_save` stays the price at
  creation.
- The monitor never asks a holding for an entry reminder (it reads only
  give-up and target for a trade in progress).
- The reminder e-mail for a holding reads "Your plan for the 120 shares you
  recorded as held (average cost $100.00 at your broker): giving up at
  $140.00, with a target of $180.00."
- **A bug found on the way, fixed in the same PR as its own commit:** for a
  considered trade already in progress the reminder e-mail printed the
  planned entry as "entered at", not the price the user recorded. The monitor
  is switched off in production.
- On the phone, the Plans row, the trade's detail and the "Move prices" sheet
  must treat a holding as one: the price labelled as the price when set, the
  broker's cost shown, no Entry field.

**Settled with the builder before H3b (2026-12-11):**

- **A second small backend PR is needed.** The positions route keeps only the
  symbol, units, cost and price; it drops the broker's `instrument.kind` and
  the account's `data_freshness.as_of`. Without them the phone cannot tell an
  option or crypto position from shares (R71) and has no broker time for the
  shares and cost (R68). Two additive optional fields on `BrokerPositionView`,
  its own PR, not part of #445.
- **A share holding** is kind stock, ETF, ADR or closed-end fund, more than
  zero units, not cash. If any non-cash holding has no kind, no count is
  shown. The same stock in two accounts counts once.
- **No blended cost.** With one account the broker's cost is kept; with two
  or more it is left empty and the screen lists each account's own. A
  fractional total is kept with no share count, never rounded.
- **Horizon** is a visible two-way choice on the holding screen, pre-set to
  the choice on the Price tab, with a line naming the signals it selects.
- No new request: holdings and kept trades come from the stores the session
  already fills.

**H3b, phone (one PR).**

- On the Target and Give-up items of "What to change", after the facts and
  evidence and before the step sentence: "5 of your 7 stock holdings have no
  kept trade." It opens the list. With none uncovered: "Each of your 7 stock
  holdings has a kept trade." and no row.
- The list: each uncovered holding with shares, average cost and the price
  now, each with its time and source.
- The screen for one holding: what is held (R68); the price now with its
  time; "Give up at" and "Target", using the trade screen's own price boxes
  and any level it already offers, with its source; what each price comes to
  in dollars on the shares held, and against cost when cost is known; one
  button that keeps it. After saving it is in Plans with the other trades in
  progress, and the count goes down.
- Sample-account fixtures for all of it, and a strip in light, dark and the
  largest text size.

**Left out on purpose:** option positions held (shares only); an entry to
this from Plans or the company page; checking on the server that the user
really holds the stock (the "I placed it" path does not check either).

#### Left out on purpose

- **Storing trades in Livermore's database.** It would keep history older
  than the broker gives; it is a separate decision.
- **Moving an option's premium into the shares' cost on exercise or
  assignment.** Named as left out instead.
- **The website.** Its panel and page are not edited; they belong to the
  website revamp.

#### Not known

- Which way Jimmy's broker fills `symbol` on an option row, and what an
  expiry row carries. The H1a log line answers it on his next visit.
- Why the broker refused return figures (403).

#### Defaults set without asking

- The screen opens on 1Y, because a habit needs trades to rest on.
- A stock sale with no purchase is never assumed to be a short.
- Returning to the screen within the hour shows the same read, with its time.

#### Who merges

Jimmy, 2026-12-11: "Yes, build Slice H", answering "same arrangement as G
(IOS: Livermore builds, I approve and merge)". The planning session reviews
and merges the PRs of Slice H only, and that authority ends with the last of
them. H4 was added by Jimmy to this slice on the same day and is its last PR. H3 was agreed after the slice closed ("yes, build H3"). Jimmy named #445 and #446 ("Merge both"), then said "merge the logging PR when it's ready and keep working and finishing up H": the planning session merges the logging PR and H3b after review, and nothing beyond Slice H.

**Slice H is merged (2026-12-11):** H1a #440 and H1b #441 (backend, deployed),
H2a #442, H2b #443, H4 #444; main `bd16ef0`. The planning session's merge
authority for Slice H ended with #444. What changed against this plan while
building:

- Reasons grew from seven to ten (`no_date`, `transferred_out`,
  `expired_no_record`), each settled with the builder before H1a.
- The split reconciler now counts reinvested dividends and transfers; before,
  a restated history with one reinvested half share had its split applied
  twice ($5,527.50 reported for $1,002.50).
- "What to change" has no tappable action. A kept trade cannot lack a price
  and the trade screen reads only as a purchase, so the step is one sentence.
  H3 (a target and give-up price on a stock already held) is proposed to
  Jimmy and not agreed.
- A timing habit is offered only with three or more trades (the backend has
  no materiality mark for timing past $1).
- "What was left out" moved into the collapsed details; its count and largest
  reason stay in the answer. This changes Slice G's R49 ("always shown") to
  "always counted in the answer".
- The broker's figures come from one new route; a refusal reads "Livermore
  was refused …", not "your broker refused".

**Not verified by anyone:** the screen against a real linked account (no
`snaptrade: activity_shape` line in production yet, so option handling is
unchecked against real rows); VoiceOver on a device. **Not decided:** whether
each reinvested-dividend lot should count as its own closed trade. The record
is `agent-system/REVAMP_BUILD_WATCH.md`, "Slice H".

---

### Slice I — Your trading, third pass: the ceiling and timing, drawn (asked 2026-12-12)

**Status: merged 2026-12-12. I1 #450 (`32af23e`, backend, deployed); I2 + I3 + I4 through #453 (`2164f65`).**

Jimmy: "on you trading page, I think what to change can be removed, instead,
we should feature: the most it could come to, timing with a more innovative
graphical and summary chart and tables, let's not bound by what's built on
website".

**The page, top to bottom.** Range picker and the answer (as built) → **The
most it could come to** (open, follows the range) → **Timing** (open, whole
record, its own dates) → "Every trade in this range" (as built) → three
collapsed details: "The record in full", "Your broker's figures", "What was
left out".

| # | Requirement |
|---|---|
| R74 | "What to change" is removed: the section, its steps and its ordering. Each fact it showed is shown in the block it came from (exits and fills in the ceiling block, the timing habits in Timing). |
| R75 | The H3 row ("N of your M share holdings have no kept trade") lived inside "What to change". It stays on the page as its own row under the answer. |
| R76 | **The ceiling, drawn.** The headline; one bar split into its three parts (when you sold, the prices you filled at, fees), each with its dollars and "N of M"; the parts add to the headline as they do today. |
| R77 | **Sales, two sides.** One bar from a centre line: dollars of sales that look early one way, dollars that look well timed the other, with the close date they were priced at. Shown only when the backend sends both sides. |
| R78 | **Fills in the day's range.** A low-to-high strip with a mark for the average buy and one for the average sale, the midpoint ticked, "N of M fills". |
| R79 | **By stock.** A table of the exit figure per stock, both signs, largest first, with the number of sales. Needs the backend (I1). |
| R80 | **Every closed position, one line each.** From entry: a bar from the deepest fall to the best point while held, a mark where it was sold, a ring where the stock was 20 trading days after the sale. Newest first, twelve shown, "Show all N". A tap opens the trade's evidence view (as built). Needs the backend (I1). |
| R81 | **The stock after you buy, and after you sell.** Two small charts at 1, 3, 5, 10 and 20 trading days: the median as a line, the middle half as a band, each with its count. The sale chart shows the stock's own move (the API's exit figures are negated; the phone turns them back). When every horizon's middle half straddles zero the chart says "No consistent pattern" and draws the band only. |
| R82 | **How each position ended.** One square per measured position, in rows by which test it met, each row worded as what the test checks, with its count; the five costly tests carry their what-if dollars. The tests that went the user's way and "none of the tests" are rows too. |
| R83 | **Kept of the best gain; how far it went against you.** The median share of the best gain kept, as a bar with its count. The median deepest fall for trades that worked and trades that didn't, as two bars with counts, with the same-day note. |
| R84 | **What the chart looked like when you bought.** A table by setup: positions, wins, median result, median deepest fall, median share kept. Each setup is worded as the test it applies at the moment of the buy. Rows keep their count however small; nothing is recommended. |
| R85 | Every chart has its numbers beside or under it as text or a table, a spoken summary, a mark that does not depend on colour alone, and a layout that holds at the largest text size. |
| R86 | The honesty rules of G and H hold: every what-if says so, every figure has its count and dates, the two blocks' dollars are not to be added together and the page says so once. |
| R87 | The ceiling block paints with the record. Timing loads after it and on its own (R54): its place holds a skeleton of the same height, and nothing above it moves when it arrives. |

**Backend, additive, no new broker or provider call (I1).**
- `TimingView.episodes`: every measured position with `symbol`, `opened_on`,
  `closed_on`, `units`, `entry_price`, `exit_price`, `realised_return`,
  `mae`, `mfe`, `after_exit_5d`, `after_exit_20d`, `outcome`, `setup`, and a
  same-day flag. Newest first, capped, with the total.
- `exit_gap.by_symbol`: per stock, the dollars and the number of sales
  measured.
- `openapi.json` regenerated. The website reads neither field.

**Order.** I1 backend → I2 the ceiling block → I3 Timing, with "What to
change" removed and the H3 row moved in the same PR → I4 polish pass with
the ui-ux-pro-max skill (as Jimmy asked for H).

**Left out on purpose.** The website's trading panel is untouched. No new
measure is invented: every figure drawn is one the backend already computes.
No advice replaces "What to change".

**Not known.** How the charts read on Jimmy's real record (the mock uses
sample numbers). How many of his positions are measured: the line-per-trade
chart is only as full as that count. Whether his exit profile has a
consistent pattern at all.

**Defaults taken, Jimmy can overrule.** The H3 row stays (R75). Twelve
positions before "Show all". The sale chart shows the stock's own move, so
"rose after you sold" reads upward. The page still opens on 1Y.

**Who merges.** Jimmy, 2026-12-12, to "Build Slice I as drawn?": "Yes, build
Slice I, and finish". The planning session reads "and finish" as the
arrangement of G and H: IOS: Livermore builds, the planning session reviews
and merges the PRs of Slice I (I1 to I4) and nothing else, and that authority
ends with the last of them. It does not cover PR #449 (the Today floor) or PR
#399. Jimmy was told this reading the same day and can overrule it.

**Settled with the builder before I1.**
- Every figure drawn is the backend's. The ring on a position's line is the
  stock 20 trading days after the sale *measured from entry*; the backend
  sends that figure, the phone does not multiply returns.
- `episodes` is capped at the 200 newest, with the total beside it.
  `exit_gap.by_symbol` sums to `exit_gap.dollars` and a test says so.
- The sale chart's sign is turned back on one side only (backend or phone,
  the builder says which), with a test.
- Whichever of #449 and I1 lands second regenerates `openapi.json`.

**Slice I is merged (2026-12-12).** I1 #450 at `32af23e` (backend,
deployed); I2, I3 and I4 together through #453 at `2164f65`; #451 and #452
closed as landed through #453. The planning session's merge authority for
Slice I ended with #453. What changed against this plan while building:

- **Open positions.** The timing analysis holds positions still held. On main
  before this slice, a setup's win rate divided wins by every position
  (2 closed winners and 1 open read 67%), and the phone called every counted
  position "closed". I1 added `SetupView.closed` and `episodes_open`; the
  win rate is over positions with a result; the coverage line reads
  "Measured on N of your M positions… K of them are still held. The other J
  are in stocks Livermore holds no price history for."
- **R80.** Still-held positions are not drawn and the card says how many. A
  tap opens a new view of the position's own figures (no per-position
  evidence view existed).
- **R82.** The card is "Which test each position met": a still-held position
  can meet a buy test, so every measured position is counted and the card
  says how many are still held.
- **R77, R79.** "Looks early" is grey and hatched, never the loss red; the
  by-stock rows say "Looks early" or "Well timed" with no plus or minus.
- **R76.** Fees have no count on the wire; the row says "what you paid; not
  a what-if".
- **Removed with "What to change":** the collapsed timing detail and its
  habit tables, and the `.sales` / `.buys` trade-list filters nothing opened.
- **One PR for three.** The planner told the builder not to merge main into
  the stacked PRs; GitHub then refused them after #450 merged. I2 to I4
  landed as one squash through #453, whose head held the other two reviewed
  heads; they can only be reverted together.

**Not verified:** any of it on Jimmy's real record; VoiceOver on a device.

## 7. What the backend has today

| Need | Today |
|---|---|
| Account value | **Built (A2, #404; in the app with A2b, #405).** `GET /api/snaptrade/account-value` returns each linked account's value and one total, with its date and a note when an account is left out |
| Stored trades | **Built (B1, #406).** `/api/trades` and the table `trade_plans`: save, list, move prices, record the entry, close with how it ended. Saved strategies, position states and option plans are left alone |
| Monitor on a price the user set | **Built (B2, #407), switched off.** A job every 5 minutes, 9:30–16:30 New York time, reminds once each for entry, give-up and target, in the app and by email, and never changes a trade. It runs only when `TRADE_MONITOR_ENABLED` is set, which is Jimmy's to do. Regular hours only. The older position-exit check (every 5 minutes, Mon–Fri 14:00–20:59 UTC, and daily) is unchanged |
| Reminders | Notice inbox (`/api/me/notices`) and email exist. **In the app since B4 (#409, #410):** Watch, "I placed it" and Plans at the top of the Actions tab, with "Needs you" counted on the tab; `GET /api/trades/reminders` tells the app whether reminders are being sent |
| Signals on the server | **Built (B3, #408).** The device's arithmetic ported to the server and held equal by one fixture both test suites read. The monitor reminds when two of the three weighted signals turn against a trade, once per turn. Same off switch as the monitor |
| Today's move against a normal day | **Built (C1, #411).** `GET /api/today/moves` for up to 50 symbols: the move, the 14-session average range on completed days, and the ratio, with the session the move belongs to |
| Sector money flow | **Built (C1, #411).** `GET /api/today/sectors`: five weekly Chaikin Money Flow values per sector fund and the 5-day return; `GET /api/today/sectors/{etf}/stocks` orders a sector's stocks by how unusual today is |
| Watchlist | Stored on the agent profile (`/api/agent/profile`). Removing the Agent tab must not remove it |
| Chat | `/api/chat/conversations/{id}/messages`: signed-in, streamed, with tool calls. News at `/api/news/market` and `/api/sentiment/{symbol}/news`. Needs a language model configured. **Ask built on the backend (D1, #415), switched off:** `POST /api/ask` answers one question from news and market data the server gathers, names what it used, and withholds an answer it cannot check; `GET /api/ask/status` says whether it is on. Each answer calls the language model, so it costs money; `ASK_ENABLED` is Jimmy's to turn on |
| Trending on Reddit and X | Nothing. In the backlog |
| Largest companies by market value | **Built (C1, #411).** `GET /api/today/largest`, each row with the date its market value was read. Values are from different days and 11 are missing, so the order is approximate |
| Push notifications | None; waits for the Apple Developer account |

---

## 8. Out of scope

- The website.
- Named setups, the setup list, the five-question plan screen and its
  standards, and sourced setup defaults. All from the 2026-12-03 version; all
  dropped.
- Short-selling, paper trading, a journal of results, placing orders.
- Reach, noise, path and gap evidence; the user's own record; event risk.
- Work on the Financials tab.
- Push notifications, and reminders outside regular market hours.
- Covered calls and protective puts.
- Changes to sign-in, billing or tiers.

---

## 9. Open questions for Jimmy

- **Q1. Reddit and X trends — MOVED TO THE BACKLOG 2026-12-05.** To be solved
  later; no provider chosen or checked.
- **Q2. "Signals turn against you" — DECIDED 2026-12-05: two of three.**
- **Q3. Today for an empty list — DECIDED 2026-12-05:** the largest companies
  by market value. Still the planning session's default: where ticker search
  sits (Today's header).
- **Q4. The signal weighting** in §3.3 is the planning session's proposal.
  Confirm or change which three lead for each horizon.
- **Q5. Exit emails for retired strategies.** Strategies saved from templates
  stop being shown (decided 2026-12-05), but the backend still checks their
  positions and emails exit notices. Stop those, or leave them? *Default:
  leave the backend alone and say so in C3.*
- **Q6. The agent's background scan** keeps running after its tab goes.
  *Default: leave it and say so in C3.*
- **Q7. How strong the readout may be.** The app's existing rule is that it
  describes and does not recommend. "Ahead of break-even" describes the past.
  The earlier brief suggested a securities lawyer review the framing before a
  public launch; the plan takes no view on whether that is needed.
- **Q8. Tiers.** Which plan gets how many watched trades and chat questions.
- **Q9. Where the entry starts.** The trade screen opens with the entry at the
  price now. The prototype opened it at a key level above the price (a
  breakout). *Default: the price now, since "Trade now" recalculates from it
  anyway.*
- **Q10. How long a try may run.** 60 trading days for both horizons. A
  long-term trade may want longer. *Default: 60 for both.*

---

## 10. Traps for the building sessions

- **A removed screen is not a removed endpoint.** The watchlist lives on the
  agent profile; the brokerage link feeds sizing. Take out the way in, not the
  service.
- **Say what stops working.** Every removal PR lists what a current user can
  no longer do.
- **Reachability** (backlog §5b): for each PR, what does a user tap to reach
  this, and what makes that control appear? Slice A ships before Plans exists;
  a considered trade must still lead somewhere real.
- **Two kinds of number.** Loss at the give-up price is arithmetic. Odds and
  duration are a record of the past. Keep them apart in words and in layout.
- **The prototype's odds are invented.** Use the real replay; do not port the
  prototype's formula.
- **No claim without its working.** If a number cannot open to its arithmetic,
  it does not go on the screen.
- **Method cards cite real sources.** Verify each citation; where there is
  none, say "Livermore's own calculation".
- **Dates stay visible** (CLAUDE.md invariant).
- **One screen means one screen.** R20 is checked on a real device size, not
  assumed.
- **The iOS contract is generated.** Regenerate `openapi.json` with the
  script; never edit it by hand.
