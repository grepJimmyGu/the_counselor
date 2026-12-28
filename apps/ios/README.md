# Livermore for iOS

A native SwiftUI client for the Livermore API. It talks to the FastAPI backend
directly; the website is not in the path.

## Status

What the app does, and how far each part has been checked.

> **Since C3 (two tabs)** the rows for building a strategy, saved strategies,
> acting on a strategy, Actions, the order ticket and options describe screens
> a user can no longer reach. See "Two tabs (revamp C3)".

| Area | What a user can do | Checked |
|---|---|---|
| Research | Market strip and a watchlist with sparklines; search; company page in two tabs — **Financials** (the latest 10-Q or 10-K: what changed, flagged; every metric's nine-quarter trend) and **Price** (chart from today in 5-minute steps to five years, signals, trend model, key levels, entry and exit test); news & sentiment; supply chain | Price tab against production. Financials against real SEC data through a local backend — the endpoint is PR #376, not yet deployed |
| Live prices | Prices on every screen refresh every 10 s while visible, with "Prices checked 9:18:17 PM" beside them | Against production |
| Build a strategy | Pick one of the website's templates; choose tickers and period; change capital, costs, the rule's numbers, risk level and the stop/targets; run the backtest; change settings and run again | Against production, signed out (one run) |
| Save and re-test | Save a result; open a saved strategy and test it again with changes, saving the result as a new strategy | Sample data only |
| Strategies | Saved strategies, today's signal, open positions revalued on the live quote with stop and next target | Sample data only |
| Act on a strategy | Buy at your broker from a strategy or company page; tell Livermore about a position you hold so its exits are watched | Sample data only |
| Actions | Exits a strategy signalled, each resolved by selling at the broker, recording a sale made elsewhere, or keeping the position; updates from strategies and screens, one row per source, most important first: read, mute (notices and emails), see a source's history, open the strategy | Sample data only |
| Brokerage | Link Robinhood, Schwab or another SnapTrade broker; accounts and holdings; order ticket (fill in → broker's numbers → confirm → receipt) | Sample data only |
| Options | Until A4, from a company page (the row is gone; a call or put is now chosen on the trade screen): pick what you want from the stock (up, down, income on shares held, protection for them); the app fills in a real call or put and shows cost, the most you can lose and make, the breakeven and a payoff chart; change expiry, strike and size; save the plan; get the order written out for your own broker, with the steps to enter it; open Schwab's or Robinhood's app from the ticket; ask the linked account whether the order is in | Sample data only; the backend against the real provider |
| Account | Sign in with a password, Face ID or Google; create an account under the password rules; reset a forgotten password by emailed code; change the password; sign out | Sign-up, the breach refusal, show/hide and Face ID on the simulator against a local backend. Google, the iPhone's suggested password and automatic saving are not yet seen working: see "Signing in" |

**"Sample data only" means the screens and the full flow run, but against
fixtures.** Launching a debug build with `-demo` signs in a made-up user and
answers every account endpoint from `DemoData`; the screens are marked "Sample
data". The fixtures are run through the real decoder in the tests, so they
cannot drift from the schema. The sample account reaches the network only for
public read-only calls (quotes, search, company data, price history) — it
cannot send an order.

```bash
xcrun simctl launch booted com.livermorealpha.app -demo
```

**Still to be seen against a real account:** a successful sign-in and
sign-up, saving a strategy, the signed-in backtest, the Strategies and
Actions tabs with real data, linking a real brokerage, and a real order. The
first five need someone to sign in on the device; the last two also need the
backend's SnapTrade keys and, for orders, `SNAPTRADE_TRADING_ENABLED=true`.

Research and one backtest work without an account, as on the website.

## Design

One visual system, in `Sources/LivermoreUI/Design/`:

- **`Theme.swift`** — the website's palette (`apps/web/src/app/globals.css`),
  converted from OKLCH, with its own light and dark values: `brand`, `gain`,
  `loss`, `caution`, and the `canvas` / `surface` / `well` layers. Gain and
  loss colours are used for gains and losses and nothing else.
- **`Components.swift`** — `Card`, `StatTile`, `ChangePill`, `Tag`, `Notice`,
  `DetailRow`, `ScoreRing`, `ScoreBar`, `Sparkline`, `LevelBar` (a position
  between its stop and target), the primary and secondary button styles, and
  `bottomBar`, which pins a screen's next step above the tab bar.

Conventions the screens follow:

- **A date or a category sits above every headline** (`eyebrowStyle`), never
  in a footer.
- **Numbers use tabular digits**, so a refreshing price does not jitter.
- **The next step is always on screen**: Run, Save, Trade and Send live in the
  bottom bar rather than at the end of a scroll.
- **Loading shows the page's shape** (`SkeletonBlock`), not a spinner.
- **Long explanations are collapsed to their first sentence** with the rest a
  tap away ("Why", "Before you rely on it").

### How an option plan's numbers are worked out

`OptionPayoff` is arithmetic on a plan's legs and nothing else: profit at
expiry is a line with corners at the strikes, so the most that can be lost or
made and the breakevens come from those corners. There is no pricing model
and no probability anywhere on the screen. The one thing read off the market
rather than the plan is the shaded band on the chart: what the call and the
put at the stock's price cost together, either side of that price.

Every price on a plan is from one close, the stock's included, and the date
is the first line of the screen. The chart is read with a slider under it
rather than by dragging on it: on iOS 26 a sideways drag on a pushed screen
is the system's "go back", and it closed the plan.

In `-demo` the builder runs on NVIDIA's real chain from 2026-11-20
(`Demo/option-chains-nvda.json`), cut to five expiries.

### Where the price chart's numbers come from

The company chart is built on the device from `/api/data/daily/{symbol}` (the
stock) and the same call for SPY, fetched once per launch and cached
(`PriceHistory`). Ranges, the period return and "vs S&P 500" are all computed
from those closes (`PerformanceSeries`), so the three always describe the same
days and always end on the latest close.

**1D and 1W** come from `/api/data/intraday/{symbol}?range=1d|1w` instead:
the latest regular session in 5-minute bars, or the latest five in 30-minute
bars (FMP), with the official close they are measured from
(`IntradaySeries`). The days sit side by side with no nights or weekends, a
finished day ends on the exchange's close, and while today's session is open
the line ends on the live quote, which is newer than the newest bar. The chart
reloads every minute during the session; times are New York (ET). FMP's bars
run about 2 minutes behind and include the bar still being made, which is
drawn where it was read, never past now.

`/api/market/sector-comparison/{symbol}` looks like the endpoint for this and
is not used: for ranges longer than a month its series stops on 2026-09-10,
which made NVDA read "+17.0% past year" when the true figure was −16.4%.

The watchlist and "recently viewed" are kept on the device (`Watchlist`,
UserDefaults). They are not the website's community watchlist.

## The company page: what changed, and where the price stands

Two tabs, Financials and Price, with one button in the bottom bar:
**Consider a trade**, which opens the trade screen on the key levels (revamp
PR A4, 2026-12-06). Until A4 the bar had "Test a strategy" and "Trade", both
tabs ended in a *Decide yourself / Let a rule decide* card, "More on" had an
Options row, and the Price tab had the entry and exit test; all of those
ways in are gone from this page. The screens behind them stay in the app:
the template gallery and the order ticket are reached from other tabs, and
saved option plans open from Strategies.

The page has three rules, set by Jimmy on 2026-11-17:

1. **No general introduction.** Nothing about what the company is or how it
   makes money. It opens on the latest filing.
2. **No fixed framework.** A topic (demand, cash, dilution, debt) appears only
   when a figure moved enough to raise it. A quiet quarter has a short list.
3. **Facts, not assumptions.** Every sentence is arithmetic on a filed figure
   or a measured price. Nothing says what will happen, and nothing says buy
   or sell. The backend test suite fails a finding containing "will",
   "should", "expect", "buy" or "sell".

### Financials — the latest 10-Q / 10-K

Built from `GET /api/company/{symbol}/filings` (backend PR #376), which reads
the company's own XBRL figures from SEC EDGAR.

| Card | Shows |
|---|---|
| Against its own history (K1) | First on the tab: the one figure in the latest quarter furthest from the company's own last eight — the backend's sentence (facts and dates only), the quarter, period end and filing date, and a link to the filing; up to two more beneath it, smaller. When nothing is far from its history: "Nothing in the latest quarter is far from its last eight." VoiceOver reads each sentence with its dates as one element. The ranking is `rank_unusual` in `apps/api/app/services/filing_financials.py` Under it (K5a), "The company's release, {date} · N days before its 10-Q" ("the same day as" for zero) opens the 8-K's Exhibit 99.1 on sec.gov; hidden when the company filed no Item 2.02 8-K. Nothing is read out of the release |
| Latest quarter | Form, filing date and period; revenue, operating margin, EPS and free cash flow, each against a year ago and last quarter; a link to the filing on sec.gov |
| What changed this quarter | Rule-based findings, most serious first, tagged *to watch*, *improved* or *to note* — e.g. receivables growing faster than sales, inventory building, profit ahead of cash, share count, debt. Each states the two figures it compared |
| Growth, Profitability, Cash, Balance sheet, Shareholders | 24 metrics (26 with K5a's contracted revenue, RPO, and RPO ÷ a year of revenue, shown only for companies that state RPO); each row has the latest value, the change from a year ago, nine quarters of bars and "9-quarter high / low" where true. Tap for every quarter with its form and filing date |
| How the market prices it | Market value, P/E, EV/EBITDA, P/S, free-cash-flow yield, ROE; the cash-flow stress test |

Fourth quarters are not filed on their own: they are the fiscal year less the
first three quarters. A missing figure is shown as missing, never as zero.

**Until #376 is merged and deployed the tab shows a notice and the annual
figures instead.** The sample account (`-demo`) serves NVIDIA's real analysis
from a bundled copy (`Demo/filings-nvda.json`, the backend's answer on the
SEC's figures fetched 2026-12-27: a lead), and Costco from `Demo/filings-cost.json`
(no lead: "nothing is far from its last eight"), so both states can be seen
without a network.

Not covered, because the SEC's company-facts feed does not carry it: segment
and customer-concentration figures, the text of the filing (risk factors,
commitments, guarantees), and companies that file 20-F or 40-F.

### Price — signals, a model, and a test

All computed on the device from the daily history the chart uses.

| Card | Shows | Code |
|---|---|---|
| The setup | Six direction signals as a tally and a sentence | `TechnicalRead` |
| Signals | A Short-term / Long-term switch. The three signals weighed most for the horizon are large cards (value, lean, a marker on a scale) under a count ("2 of 3 lean down"); the other three are a compact list. Tapping any signal opens its arithmetic with the real numbers, a chart with its reference drawn, and "Method and source" | `SignalHorizon`, `SignalChart`, `MethodNote` |
| Trend model | A log-linear fit over 3, 6 or 12 months: annual rate, R², how many standard deviations today's price sits from the line, and a ±2σ band. It measures the window; it does not project past it | `TrendModel` |
| Key levels | What levels are for, then the 50- and 200-day averages, 20-day and 52-week highs and lows and the last turning points, each with its distance from the live price and the use it commonly has; a typical day's range (14-day ATR); "Method and source" behind the ⓘ | `PriceLevels`, `PriceLevel.use` |
| ~~Test an entry and exit~~ | Removed from the page in A4: the trade screen ("Consider a trade") tries the user's prices on past days instead. `EntryExitCard` is kept, unused, until C3 | `BracketTest` |

#### Signals by horizon (revamp PR A1, 2026-12-05)

| Horizon | Weighed most | Background |
|---|---|---|
| Short-term | Price against the 20-day average · five-day move · RSI | Price against the 50-day average · three-month momentum · 52-week range |
| Long-term | Price against the 200-day average · 50-day against 200-day · against the market | Three-month momentum · price against the 50-day average · 52-week range |

- **The 20-day average and the five-day move are new.** They lean past 1% and
  2%. RSI counts as a lean only above 70 (up) or below 30 (down). These lines,
  like the 5%, 3-point and 70%/30% ones that were already there, are
  Livermore's own choice, and each method card says so.
- **"The setup" is unchanged.** Its tally and "Uptrend / Downtrend" still come
  from the same six signals, so the strategy suggestions under it are what
  they were. The three short-term signals are not in that tally. The tab
  therefore shows two counts: of 6 in The setup, of 3 in Signals.
- **"Against the market" is three months** (63 sessions against SPY), as
  before. The revamp prototype's card said one year; the card in the app
  describes what the code does.
- **Sources.** RSI and true range cite J. Welles Wilder Jr., *New Concepts in
  Technical Trading Systems* (Trend Research, 1978), checked on 2026-12-05.
  Moving averages, rate of change, the 52-week range and relative strength
  are standard definitions and the cards say there is no single source. The
  use beside each key level is trading convention, and its card says it was
  not measured on this stock.
- **The horizon is remembered** (`price-horizon` in UserDefaults) so the trade
  screen (PR A3) can read the same choice.

Checked against production on 2026-12-05 (a Saturday), in `-demo` on the
iPhone 17 simulator, NVDA: the 20-day average (−11.5%) and the five-day move
(−7.6%) match a hand calculation from `/api/data/daily/NVDA`; switching
horizon changes the three large cards; a weighted and a background signal
each open to arithmetic and a chart; the method sheet and the key-levels
uses show.

Not checked: a session under way (the market was closed, so every read ended
on Friday's close, not the price now); a stock with under 200 days of
history in the app (covered by tests only); dark mode; other screen sizes;
VoiceOver.

The defaults for the test come from the stock: the stop is two typical days'
range away and the target twice the stop. A day that touched both levels
counts as stopped, and each day starts its own trial, so trials overlap —
the card says so. From the result, "Backtest a strategy with this stop and
target" opens the trend-following template with that exit plan filled in.

#### Consider a trade (revamp PR A3, 2026-12-06)

One screen, `ConsiderTradeView`, reached for now from "Consider this as a
trade" under the entry and exit test, which carries its three prices over.
PR A4 moves the way in to the bottom bar and folds that card into this screen.

| Part | Shows | Code |
|---|---|---|
| Payoff | The loss at the give-up price and the gain at the target, at the user's size, with the ratio, the odds against break-even, and a tag: ahead of, about, or behind break-even (3 points either way) | `TradePayoff`, `TradeReading` |
| Shares / Call / Put | A call or put is priced on the strike nearest the price, at the options builder's default expiry, from the estimated chain. Contracts come from the same risk budget; when one costs more, the screen says so. Signed out: "Sign in to price an option" | `TradeOption` |
| Three prices | Typed, or moved by half a percent of the price. They start from the key levels: entry at the price now, give-up at the nearest level one to three typical days' ranges away on the losing side (two ranges when none is in that band), target at the nearest level twice as far on the winning side (exactly twice when none). Prices in the wrong order blank the payoff and say what to fix | `TradeIdea` |
| Risk | A slider from 0.1% to 5% of the account, with the dollars. With no broker linked there is no slider: one line says to link one, and the payoff is per share (per contract for an option) | `TradeIdea.budget` |
| Timing, Odds, Duration, Wind | Each opens to a clip: the prices on a ladder of key levels; the most recent winning try drawn on a chart and the last 30 finished tries as dots, with every count and its dates; a histogram of days to settle; the three weighted signals for the Price tab's horizon, each with or against the trade. Every clip ends with its working and "Method and source" | `TradeOdds`, `TradeTiming`, `TradeWind`, `MethodNote` |
| History | 1M to 3Y: the days the odds and duration are drawn from | `TradeHistory` |

- **The odds come from `BracketTest`**, extended rather than copied: an
  entry above the price fills when a day's high reaches it (at the entry
  price; a day that opens past it would fill worse), the put side is the
  mirror image, and every try is listed. Existing results are unchanged.
- **Tries too recent to have finished are counted apart** ("N still open"),
  so 1M and 3M still have odds. The ones left in finished quickly, and the
  odds card says so.
- **The odds are the target's share of the tries that reached one price or
  the other** (A3b): break-even is about those tries, so the odds are too.
  The tries that ran out of time are shown beside them ("167 of 240 ran
  out"), not inside them. A3 first counted them in, which read NVDA as 1%
  against 33% when the comparable figure was 3 of 73, 4%.
- **Duration is the median over tries that reached either price**; tries
  that ran out of the 60 days are not in it. The 60 days, the 3-point line
  and the starting rule are Livermore's own choices, and each card says so.
- **Sizing reads the linked accounts' value** (revamp A2 / A2b): the
  brokerage link reads `GET /api/snaptrade/account-value` once when it loads,
  and the trade screen sizes against its `total`. The risk row shows the
  total and the date it is from ("of $40,000 · Dec 4"), and any `note` beside
  the size, so a total that leaves an account out says so. With no total
  (none linked, two currencies, no value from the broker, a failed read)
  there is no size, and the line says why. `-demo` answers with a made-up
  $40,000 account through the same call. Checked 2026-12-06 on the iPhone 17
  simulator, including a partial total's note (a temporary sample answer).
  Not yet seen against a real linked account.
- **Sources.** Break-even and risk per trade cite Van K. Tharp, *Trade Your
  Way to Financial Freedom* (McGraw-Hill, 1998; second edition 2006), checked
  2026-12-06. Odds, duration, timing and wind are Livermore's own
  calculation, and their cards say so.

Checked on 2026-12-06 in `-demo` on the iPhone 17 simulator, NVDA at the
Friday 2026-12-04 close ($138.81), against production daily prices: the
screen's 1Y counts (252 days tried; 3 reached the target, 70 the give-up
price, 167 ran out of time, 12 still open; median 28 days) match an
independent Python replay and the existing entry and exit test's two blocks
added together, for shares and for the call's prices. Call pricing and the
over-budget line show on the sample NVDA chain.

Not checked: a session under way; a signed-out session; dark mode;
VoiceOver; larger text sizes (the screen scrolls there).

#### The way in (revamp PR A4, 2026-12-06)

The company page's bottom bar has one button, "Consider a trade", which
opens the trade screen with the prices from `TradeIdea.starting`. It is off
until the price history has loaded. What a current user can no longer do from
the company page: open the strategy template gallery ("Test a strategy" and
"Let a rule decide"), open the in-app order ticket ("Trade", "Buy", "Sell",
"Buy at your broker"), open the options builder ("Options"), run the entry
and exit test, or send its stop and target to a strategy backtest.

Checked 2026-12-06 in `-demo` on the iPhone 17 simulator, NVDA: both tabs
scrolled top to bottom before and after; the only differences are those
five. NVDA opens from the new button at $138.81 / $124.30 / $171.22.

#### Trade now (revamp PR A3b, 2026-12-06)

"Trade now" in the trade screen's bottom bar opens "Take it to your broker"
(`TradeNowView`, `TradeTicket`): the order to enter, dated, with Copy and,
for a linked Schwab or Robinhood account, "Copy and open <broker>" (the
hand-off the options ticket already uses). Livermore sends no order request.
The button is off while the trade cannot be entered: prices in the wrong
order, an option not yet priced, or no contract within the budget.

The order type follows the entry: at the price now, "Limit, about"; below
it, a limit that waits; above it, a buy stop order, with a line saying why
(a limit above the price would fill at once). A call or put shows the
contracts, the premium as a limit, the most it can lose, and the stock
prices that end it. "I placed it" and Watch are B4.

Checked 2026-12-06 in `-demo` on the iPhone 17 simulator, NVDA: the bar
leaves the history bar 44 pt clear; the ticket reads 15 NVDA, limit about
$138.81, stop $113.13, target $190.17, $385 at risk. The sample broker is
not Schwab or Robinhood, so only Copy shows there.

The cash-flow stress test (`CashFlowModel`, `RevenueShock`, `ValuationView`)
is unchanged: five years of free cash flow at one growth rate, a terminal
value, a discount rate, net cash and a share count, with a sensitivity grid.
`CashFlowModelTests` reproduces a published model's results from its inputs.

The sample account passes public market data (quotes, daily history, the 1D
and 1W prices, the overview) through to the live API, so the Price tab is live
in `-demo` too.

## Ask (revamp D2)

A question about a stock or the market, answered by the backend's `/api/ask` (D1) only from the news and market data Livermore collected. Signed in only; the server's `ASK_ENABLED` is off until Jimmy turns it on.

- **The bar** is Today's first row. It reads `/api/ask/status` when Today opens, on returning to the app and on pull to refresh (never signed out) and says the truth before anything is typed: "Sign in to ask…" (opens sign-in), "Ask isn't switched on yet", "Ask has no language model configured", "Ask again after 3:25 AM", or the field with "17 left today". Every answer's `questions_left` / `resets_at` updates it at once.
- **The screen** (pushed on Today's stack): the line saying where a question goes, built from the status route's `provider_host`; up to three starting questions from Today's tile order (each sends `symbol`); each answer as one paragraph, a picture drawn from `picture` (30 closes with Swift Charts, or five weekly money-flow blocks), "What this used" with source and date (news opens in Safari; the drawn item is tagged), "Open AAPL", "Also named", and a sector answer's "Open Technology" sheet. Every status has its own plain state; `rejected` never shows the paragraph. The field stops at 500 characters and shows a count past 400; a 422 puts the question back in the field.
- **Nothing is kept:** this visit's questions and answers live in `AskStore` in memory, cleared on sign-out. No history view.
- **Sent:** `{question, symbol?}` and the bearer token, nothing else (`AskTests`).
- **Sample account** (`-demo`): answered from fixtures as the real route would answer (a symbol, two symbols, a sector, the market, "should I buy" described, an unknown `$TICKER` found nothing); nothing is sent. `-demoAskOff`, `-demoAskCap`, `-demoAskStatus <status|network>` and `-demoAskDraft <question>` show every state.
- Checked against: `AskTests` (14) with the generated client; the sample account on an iPhone 17e (390 × 844), light, dark and one larger text size. Not checked: a real answer (Ask is off in production).

## Today, second pass (revamp E3)

Order on the screen: **Market today**, Ask, Your stocks, Prices you care about, Where money moved, Recently viewed. The Markets and Watchlist sections are gone.

- **Market today.** Short cards that scroll sideways: the name, the number (an index in points, a fund in dollars, R27) and the day's move (the quote's own change).
  - **Cards (`MarketTodayStore`).** The chosen cards, their last quotes and the catalogue (`GET /api/today/markets`) are kept in UserDefaults. A launch draws the last numbers at once, with one time line under the row, and refreshes behind. A new install starts from the four broad indexes.
  - **Catalogue.** Re-read in the background at most once a day, and on pull to refresh.
  - **Choosing cards.** "Edit" or the last card opens a search over the catalogue with a switch per entry. The last one stays on and says so.
  - **Tapping a card** opens its panel (E4) under the row; tapping it again, or Close, shuts it. The panel (`MarketPanelView`, `MarketPanelStore`, `MarketPanelMath`):
    - the number, the change for the range shown and the dates both refer to; an (i) with the basis;
    - 1D to 10Y from `/api/today/markets/{id}/series`; a range in the catalogue's `not_covered` is disabled and says where stored prices start (R30); `covered: false` shows the route's reason;
    - a dashed line at the value the range is measured from (the previous close for 1D/1W, R28); a slide reads a date and its change from that value; hold 0.4 s then slide selects a range, "Zoom in" redraws on it from the points already loaded, "Reset zoom" returns;
    - Top 3 / Bottom 3 exactly as `/movers` answers (or its reason, or the catalogue's `members_note`), asked for when a range opens or a selection is released (R32, R37), once per query, never again on its own;
    - series kept for the session (1D/1W re-read after a minute); the chart on screen stays until the next one arrives.
- **Add,** on Your stocks and on Prices you care about, opens one sheet: search, and "Add from a screenshot of Stocks". From Prices you care about it also takes an optional price to watch (`WatchedPrices`, on the device, never a reminder, R33). Adding follows the stock, so it shows in both sections.
- **Prices you care about** lists every followed stock:
  - **First, rows with a level:** an open trade's entry, give-up or target, or a watched price, nearest to its level first.
  - **Then the rest:** the watchlist and holdings, most unusual move first, three shown, then "Show all".
  - **Each row:** price and move come from the moves the tiles already read. The month line is `market/overview`, asked only for rows on screen that don't have one yet, after everything else, with a 6 s limit, once a day (`MonthLines`).
  - **Removing a stock:** swipe a watchlist row; a watched row can also "Stop watching". Holdings and trades have no swipe.
  - **Reordering by hand is gone.**
- **Loading (R36, R37).**
  - Every Today store call is single-flight (a second trigger joins the first; launch used to make each call twice).
  - The stocks and sectors are read together, and the brokerage beside them, so the tiles never wait for it.
  - Today's only live quotes are the cards'.
  - Measured on an iPhone 17e against production: 6 requests at launch before, 3 after for a new user.
- **Sample account:** the catalogue, series and movers routes are answered by the real API.

## Two tabs (revamp C3)

The app is **Today** and **Plans**, with an **Account** button at the top right of both.

- **Today** is the Research screen: Market today, Ask, Today's treemap, prices you care about, where money moved and Recently viewed (since E3); search, the company page and the trade screen open from it. It works signed out.
- **Plans** lists every trade kept with Watch or "I placed it". Signed out it says to sign in with the Account button. Its badge counts trades with unread reminders.
- **Account** opens as a sheet: the account, Brokerage (holdings and sizing only; no orders) and sign out. Signed out the button opens sign-in, which closes itself once signed in. If the user's portfolio agent is on, a row turns it off (`PUT /api/agent/profile` with `enabled: false`); there is no other agent screen.
- **At launch, signed in:** `GET /api/trades`, `GET /api/trades/reminders`, `GET /api/agent/profile`. The notice inbox, unresolved exits and agent findings are no longer read.
- **Unlinked, still compiled:** Strategies and strategy detail, Declare a position, the template gallery and setup, the Agent tab and its chat and settings, Actions (exits, notices, mutes), saved option plans, the option builder and both order tickets. `TwoTabsTests` parses `LivermoreUI` and fails if any of them can be reached from `RootView`. The sections below on strategies, the agent, orders and options describe those files, not what a user sees.
- **The watchlist** stays on the device (UserDefaults), across sign-out and sign-in.
- Checked against: `TwoTabsTests` (5); the sample account and signed out on an iPhone 17e (390 × 844), light, dark and one larger text size.

## Your trading (revamp G1)

The user's own record, read back from their broker. Reached from one row at
the top of Plans; the screen is pushed on Plans' stack.

- **The request:** `GET /api/snaptrade/behavior?start_date=` for the range
  picked (1M, 6M, 1Y; 1Y first), counted back from today in the phone's
  calendar. Read once per range per visit (`TradingRecordStore`), again on
  Try again or pull to refresh, and forgotten at sign-out. Since Slice H the
  backend reads the broker's whole history once an hour and matches every
  sale against all of it; the range only chooses what is reported, so a
  range switch asks the broker nothing (R59, R65).
- **The answer (H2a, R61):** the dates, realised profit and loss, closed
  trades, and the win rate with the average win and loss, then one line from
  the answer's `coverage` block, "90 buys and sales read from your broker, 9
  left out.", which opens the trade list on the ones left out. Under it, any
  account that could not be read, named (R63), and when the record was read,
  where the broker's history starts, and that the broker refreshes once a day
  (R64). "How long you held" follows in its own section. The words are in
  `TradeCoverageText`.
- **What to change (H2b, R62),** under the answer: at most three items, one
  per price a trade is decided by (Target, Give-up price, Entry price). An
  item shows only when one of its habits is material: the exit gap
  (`exit_gap.is_material`), buy fills (`remedies` has `entry_timing`), and
  timing habits with dollars and at least three trades (`premature_exit`, `giveback` → Target;
  `panic_exit` → Give-up; `early_entry`, `chased` → Entry). Each habit is its
  own fact with its count, its dollars and its what-if label, never added
  together, and its trades as evidence (the range's sales or buys, or the
  timing habit's trades, each stock opening its company page). The step is
  one sentence naming the trade screen's field ("When you next consider a
  trade, the Target field is where the sale gets decided."), last in the
  item. No tappable action and no stock chosen by Livermore: a kept trade
  always has all three prices and the trade screen reads only as a
  purchase, so there is no control that answers the gap. Items are ordered
  by the largest habit in each; when timing arrives after the record, items
  on screen keep their place and new ones go below (`changeOrder`), with
  one line while timing loads. Nothing material: one line saying what was
  measured. `WhatToChangeText`.
- **Details, collapsed (H2b):** the record in full (how long you held, traded
  most, made and lost the most), the most it could come to (G2's "worth changing", renamed so it is not read as "What to change"), timing, the broker's
  figures, and what was left out, each opened by its header. The answer
  keeps the left-out count and its largest reason in view.
- **Every trade (H2a):** a row under the answer opens `TradeListView`, read
  only then: `GET /api/snaptrade/trades?start_date=` with the record's own
  dates, once per range per visit. All or Left out; each row is what was done
  (bought, sold, expired, exercised, moved in or out), the stock or the option
  contract in words ("AAPL $200 call, Jan 16, 2026"), units and price, and its
  status: "Counted: +$310.00", "Still open", or "Left out:" with the reason.
- **Opening Plans reads nothing** for the row. After the screen has read a
  range, the row shows that realised figure and its dates. Signed out the
  row opens sign-in; with no broker linked (if Today has already read the
  link) it opens Brokerage.
- **The app computes no figure.** Every number is the route's, formatted
  through `MoneyText` and `PercentText`. The words, and the three rules they
  keep, are in `TradingRecordText`: the win rate is always in one block with
  the average win and loss (and the sentence comparing them when there is a
  ratio); "winners held / losers held" shows only when `holds_losers_longer`
  is not null; every line of what was left out is shown, zero or not.
- **Dates (R50):** each answer is kept with the dates it was asked with
  (the `start_date` sent and the day it was read), and the screen and the row
  print those: "Last 12 months: Dec 11, 2025 to Dec 11, 2026".
- **States:** loading (the page's shape), no trades, bought but nothing
  closed, sold only shares bought before the range, bought and sold only
  earlier shares, broker unreadable (502/503) with Try again, too many reads (429)
  with Try again, no broker linked, links switched off, signed out.
- **Worth changing (G2)** comes from the same `/behavior` answer, so it
  follows the range picked and carries the record's dates. The ceiling has a
  headline only above zero, with "a ceiling, not an expectation" in the
  sentence beside it; the exit figure prints both sides only when both
  exist, with its count and the close it was priced at; fills print "N of M
  fills". The words are in `WorthChangingText`.
- **Timing (G2)** is its own read, `GET /api/mirror/timing`, once per visit
  (the route answers 429 past 30 reads an hour; a failure is retried only by
  Try again). It covers the whole record the broker gave, says so, and
  carries its own dates from `coverage`. It shows the two costliest habits
  with dollars above zero, each with what the figure is and that it is a
  counterfactual, and up to five of its trades under headers that name each
  number; how far trades went against the user, with both counts and the
  same-day note; and "Measured on N of M closed positions across K stocks",
  always. It loads and fails apart from the record. The words are in
  `TimingText`. Not shown: the exit-plan card, the setup table and "Save a
  rule", the markout profiles, the website's "What would answer this".
- **The headline's parts (G3b):** under the ceiling, its three parts as the
  backend added them (`recoverable.exit_gap`, `.fees`, `.execution`): when
  you sold, fees in this range, the prices you filled at. They add to the
  headline. The fill part counts buys only, and an exit gap too small to
  count is left out; each says so when its card below shows a different
  figure, and a part held at zero because it went the user's way says that.
  Fees are money already paid, not a decision: with fees the only part above
  zero there is no headline, one line naming them; with other parts the
  sentence says "fees are what you paid". `WorthChangingText.parts`.
- **The broker's own figures (G3b; one read since H2a)**, between the record
  and worth changing: `GET /api/snaptrade/broker-figures`, read once per
  visit when the screen opens. Each figure the broker refused, or failed to
  give, is said per account in words, "Your broker refused to give Livermore
  the return figures for …", never as "none reported" (R63), with one Try
  again.
  One sentence above both says they are the broker's and that Livermore does
  not see deposits and withdrawals (R53). Returns: one block per account,
  1D, 1W, 1M, YTD, 1Y, ALL and then any other timeframe as sent, printed with
  `PercentText.signedPoints`, "As of" (the day in the phone's time zone) once per account or per row when the
  rows were computed on different days; a missing figure prints "Not given".
  Account value: one line per account, never summed, the last value and its
  date, the dates covered; days with no value are left out of the line and
  counted; a currency other than USD is named. Accounts are named as
  Brokerage names them, from the link already read; only when the link has
  no accounts does the screen read `/api/snaptrade/accounts`, and with no
  names the blocks say "Account 1", "Account 2". The words are in
  `BrokerFiguresText`.
- **What was left out (H2a):** first each reason with its count, largest
  first, and sales matched only in part, with a link to those trades; then
  the G1 lines.
- **What opening the screen sends:** `/behavior` for 1Y, `/mirror/timing` and
  `/broker-figures`: three requests, side by side, each once per visit (the
  backend answers the first two from one broker read); plus `/accounts` only when the link holds none, and the
  link's own reads only if nothing else read it first. Plans sends none.
- **Sample account:** `DemoTrading`: 1Y is a year with an excluded split
  stock, sales with no cost basis, open lots, a split accounted for and fees;
  6M and 1M are a short recent stretch. Timing: `DemoTrading.timing` (two habits shown, a third not; 31 of 38 positions measured) with `-demoTimingNone`, `-demoTimingDown`, `-demoTimingTooMany`, `-demoTimingSlow`. `-demoTradingAt worth|timing|leftout` and `-demoTradingRange 1M|6M|1Y` (DEBUG) open on a block or range (also `broker`, `values-0`, `values-1`). Broker figures: `DemoBrokerFigures` (six timeframes on one day; a year of weekly values, three weeks with none) with `-demoBrokerMixed` (a second, unnamed account in CAD with mixed days, a missing figure and an unknown timeframe), `-demoBrokerNone`, `-demoBrokerDown`, `-demoReturnsDown`, `-demoBrokerRefused` (both refused, as Jimmy's broker answered), `-demoBrokerTooMany`, `-demoBrokerSlow`. Every answer carries a coverage block counted from the trade rows `/trades` returns, so the two agree; `-demoTradingUnread` names an account that could not be read. Launch arguments `-demoTradingNone`,
  `-demoTradingOpen`, `-demoTradingSalesOnly`, `-demoTradingMixed`, `-demoTradingBrokerDown`, `-demoTradingTooMany`,
  `-demoTradingSlow`, and `-demoNoBroker`. `-demoPlans` and
  `-demoYourTrading` (DEBUG) open Plans, or the screen, at launch for
  screenshots; `-demoTradingOpenDetails` opens every collapsed detail;
  `-demoTradingAt change|change-entry|change-giveUp|trades` scrolls to them; `-demoTimingWait <seconds>` holds the timing answer back.
- Checked against: `TradingRecordTests` (18), `TradingTimingTests` (12), `BrokerFiguresTests` (14), `TradeCoverageTests` (12) and `WhatToChangeTests` (7) with the generated client; the
  sample account on an iPhone 17e, light, dark and the largest text size
  (`docs/ios-polish/g1/`, `g2/`, `g3/`, `h2a/`, `h2b/`). Not checked against a real linked account.

## Plans: trades kept from the trade screen (revamp B4)

- **Watch** (beside "Trade now" on the trade screen) keeps the trade, watching. **"I placed it"** (on "Take it to your broker", or on a watched trade) records the price and size the user entered at the broker. Livermore places no order; the requests are `/api/trades*` and `/api/me/notices/read` only.
- **Plans** is its own tab since C3: "Needs you" (trades with an unread reminder, only when there is one), then every trade. With no trades it is one line. The tab's badge counts exits plus trades with unread reminders, loaded at launch (`AppSession.refreshWaiting()`).
- **A trade's page** shows its prices, its reminders as sent (the server's own words and times), and what can be done: move a price, I placed it, close with how it ended (a watched trade only as "other"), delete. Opening it marks its reminders read.
- **What is said about reminders** comes only from `GET /api/trades/reminders`: sending, not sending ("Livermore isn't sending trade reminders yet."), or couldn't check.
- Sample account: `DemoTrades` (NVDA watched with an unread reminder, an AAPL call in a trade, AMD closed). Launch arguments `-demoNoTrades`, `-demoRemindersOff`, `-demoRemindersUnknown`, `-demoSlowBroker` show the other states.
- Checked against: `TradePlansTests` (12) with the generated client; the sample account on an iPhone 17, light, dark and one accessibility text size.

## Today (revamp C2)

At the top of the Today tab (the Research screen, renamed in C3), above Markets, Watchlist and Recently viewed (unchanged):

- **Your stocks.** A squarified treemap (`TileLayout`) in a frame of a third of the visible height, never over half, the same for any number of stocks.
  - Tile weight is |today's move ÷ normal day| (at least 0.25). Colour is direction and strength, in four steps.
  - A ratio over an out-of-date normal day, or none, gets the minimum weight; the stale one is dashed and dated.
  - It shows the six most unusual, and "Show all" re-packs every stock into the same frame. A tile opens the company.
  - The list is the watchlist (newest first) plus broker holdings, up to 100, in requests of 50.
  - While the watchlist is the untouched starter list and there are no holdings, it shows the largest companies, labelled with the dates their market values were read.
- **Prices you care about.** The entry of a watched trade, and the give-up price and target of one in a trade, each as how far the price is, in dollars, percent and normal days.
- **Where money moved.** Eleven sector funds, five weekly Chaikin Money Flow blocks each, and the 5-day return. A row opens its stocks, most unusual first, "20 of 67".
- **Closed sessions** read "Friday's move" (`MoveWording`), never "today".
- **Refresh.** Prices refresh on opening, pulling, returning to the app, and with the tab's quote timer at most once a minute. Sectors refresh once per open.
- **Screenshot import.** Vision on the phone reads a Stocks screenshot. Only tickers with a price on their row, below the status bar, count (`ScreenshotTickers`). They're looked up in chunks of 50 and added only after the confirm list.
- **Typical day.** `PriceLevels.averageRange` now uses completed sessions only, like the server.
- Debug launch arguments `-demoNoBroker` and `-demoWatchCount N` show the new-user and 1/6/12/30-stock states.
- Checked against: `TodayTests` (9); the sample account on an iPhone 17e (390 × 844), light, dark and one accessibility size.

## The portfolio agent

**Since C3 the Agent tab is unlinked**; Account can only turn the agent off.
What follows describes the unlinked screens and the backend, which still runs
for anyone who leaves the agent on.

| Part | What it does |
|---|---|
| Watching | The backend checks each user's watchlist and broker holdings. With "Watch around the clock" on, it does so twice an hour through the US session whether or not the app is open; "Check now" does it on request |
| What it reports | A day's move past the user's threshold; a holding larger than the user's limit, with the sale that would bring it back; a filing from the last 30 days with items to check; exits waiting on a decision |
| Acting | Each finding offers a screen that already exists: the company page, the Actions tab, or the order ticket with the symbol and size filled in. The ticket still shows the broker's price and still needs the user's confirmation. The agent cannot send an order |
| Asking | "Ask your agent" is a conversation. The agent reads the user's portfolio, their trading record (the website's behaviour analysis), and filings through tools, and can draft an order for review |
| Per user | The move threshold, the position limit, an email switch, and notes in the user's own words that the agent reads before answering |
| While the app is closed | New findings from scheduled checks are emailed, one message per check. There are no push notifications |

Three rules are built in, on the backend: every number comes from code, not
from the model; the agent drafts and the user decides; it reports what
happened under the user's own limits and does not say what they should do.

The watchlist lives on the device, so the app sends it to the backend when it
changes; that list is what the agent watches.

Needs on the backend: the agent endpoints (`/api/agent/*`), and for the
conversation a language model (`LLM_PROVIDER`, `LLM_API_KEY`, `LLM_MODEL`).
Without a model the checks and findings still work and the conversation says
it is not switched on. `-demo` shows the tab with sample findings and a
scripted sample conversation.

## Signing in

| What | How it works | What it still needs |
|---|---|---|
| Password rules | 12 to 64 characters with a lowercase letter, an uppercase letter, a number and a symbol; no character three times in a row; no run of four (1234, abcd); not your name, your email handle or "Livermore"; typed twice. `PasswordPolicy` ticks the rules off as you type and repeats what is missing just above the keyboard. The backend applies the same rules and also refuses a password found in breach data | Backend PR for the server side. Until it deploys, the app enforces the rules and production does not |
| Seeing what you type | A new password is shown as typed; the eye hides it. A sign-in password is hidden; the eye shows it. Either way the box is an ASCII keyboard with no suggestions, so a shown password is never fed to the keyboard's dictionary or an input method | Nothing |
| AutoFill | The email and password boxes are tagged for the iPhone's password manager, so the Passwords key appears above the keyboard. On the simulator iOS also offers to save the password after a sign-in and after a password change, with no associated domain | Whether a saved password is then suggested for this app by name, rather than picked from the full list, is not yet seen; Apple ties that to the associated domain below |
| iPhone-suggested password | The new-password box is tagged `newPassword` and carries `PasswordPolicy.generatorRules`, so what the iPhone proposes passes the rules | An associated domain: the Associated Domains entitlement (`webcredentials:livermorealpha.com`) and an `apple-app-site-association` file on that domain naming `<Team ID>.com.livermorealpha.app`. Both need an Apple Developer Program team. Apple's documentation says the suggestion is offered only "in apps that have an associated domain". Not built, because there is no Team ID yet |
| Face ID | After a typed sign-in the app asks once whether to keep the password. It is stored in the Keychain behind `biometryCurrentSet`, on this device only; "Sign in with Face ID" then reads it after the face check. Turned off from Account, which deletes it. A password the account no longer accepts is deleted on first use | Nothing. Google accounts have no password, so there is nothing to keep for them |
| Google | `GoogleSignIn` runs Google's installed-app flow (authorization code with PKCE) in the system browser sheet and hands the ID token to the backend. No Google SDK | An iOS OAuth client ID from Google Cloud in `APIEnvironment.googleClientID`, and the same value as `GOOGLE_IOS_CLIENT_ID` on the backend. Without the ID there is no Google button |

**Forgotten password.** "Forgot password?" on the sign-in screen asks for the
address, the backend emails a six-digit code, and the next screen takes the
code and a new password (same rules, same checklist). Finishing signs in and
signs the app out everywhere else. The screen never says whether the address
has an account, because the backend does not. It needs backend PR #377 and,
on the backend, `RESEND_API_KEY`: without it no email is sent. Seen working
on the simulator against #377 running locally, with the code read from the
test database in place of the email; no real email has been sent.

**Changing the password.** Account → Change password asks for the current
password and a new one (same rules, same checklist). The backend signs out
every other device and hands this one a new session, so it stays signed in;
a password kept for Face ID is replaced with the new one. An account that
signs in with Google has no current password and is told to use Forgot
password instead. Needs backend PR #377. Seen working on the simulator
against #377 running locally.

To try Google sign-in before the client ID is committed, or to point the app
at a backend on this Mac (debug builds only):

```bash
xcrun simctl launch booted com.livermorealpha.app -googleClientID <id>.apps.googleusercontent.com
xcrun simctl launch booted com.livermorealpha.app -serverURL http://127.0.0.1:8000
```

`-demo -serverURL <url>` sends the sample account's live research calls to that
backend, so a new public endpoint can be seen in the app before it is deployed.

The password rules exist twice, in `PasswordPolicy.swift` and the backend's
`password_policy.py`. Their tests check the same list of passwords for the
same verdicts; change both together.

## How orders work

**Since C3 neither order ticket can be reached**; the user places trades in
their own broker's app. What follows describes the unlinked code.

Livermore is a guide; the user's broker executes. Three rules are built into
the code, not left to the screens:

1. **Nothing is sent without a preview.** `BrokerageService.place` takes a
   preview and sends only its id. There is no call that places an order from a
   symbol and a quantity. The ticket's steps are a tested state machine
   (`OrderTicketState`): sent is reachable only through fill in → price → send.
2. **What is sent is what was shown.** Changing the amount or the account on
   a ticket discards the broker's price; the Send button is not there again
   until the new order has been priced.
3. **Livermore never assumes.** A sell ticket is prefilled only with a
   rule's own share count. Where an earlier exit tier's outcome is unknown,
   no share count is stated at all (`UnresolvedExit.quantity`).

Order placement has its own switch on the backend (`snaptrade_trading_enabled`,
off by default), separate from the read-only link. With it off the app shows
holdings, says orders aren't switched on, and offers "place it in your
brokerage app, then record it here" — never a button that would fail.

## How live prices work

`QuoteStore` polls `GET /api/live/quotes` for the union of symbols the visible
screens are showing, and stops in the background. It asks every 10 seconds
while a US session is open (weekdays, 4:00 to 20:00 New York, pre-market
through after-hours) and once a minute the rest of the time, when the price is
the last trade and cannot change (`MarketHours`). Views opt in with
`.liveQuotes([...])` and read `session.quotes.quotes`.

How fresh a price can be is set by the backend's per-symbol cache — 30 seconds
today — not by the poll. PR #374 (`feat(api): fresher live quotes`) makes that
configurable (`LIVE_QUOTE_TTL_SECONDS`) and adds an optional Alpha Vantage
real-time source. Once it is deployed, refresh `openapi.json`: the response
gains `ttl_seconds` (the right poll interval) and, per quote, `as_of` (when
the price itself is from), which the app should use in place of its fixed 10 s
and its "checked at" label.

There is no streaming. Tick-by-tick prices need a WebSocket feed and a data
licence that covers redistribution; neither exists yet.

## Risk level and exits — what the backtester honours

The customise screen is a port of the website's risk presets
(`lib/strategy-picker/risk-presets.ts`), held to it by a fixture generated
from the web code:

```bash
node apps/ios/scripts/gen_risk_golden.mjs
```

Of the fields a preset writes, the backtester acts on the volatility target
only. `stop_loss_pct`, `take_profit_pct` and `max_drawdown_stop` are stored on
the strategy but nothing in `apps/api/app/services/backtester/` reads them. So
the app describes a risk level by what it changes, and offers a stop and
targets through the exit ladder (`ExitPlan`), which the engine does apply and
which is also what makes a saved strategy trackable.

### Paper bots (K3b)

A rule from "Test a rule" run forward with made-up money. After a result, "Run this rule as a paper bot" opens a sheet that states the terms (made-up money, judged after each close at that close, the next day's open shown beside each trade, no email or notification, at most 3 running) and takes a starting amount ($1,000–$1,000,000). Signed out, it opens sign-in. The server (K3a) judges; the phone shows:

- **Plans:** "Paper bots · made-up money", under the real trades, absent with no bots. A row has the rule in a few words, the bot's value and change, the held value and change, in the stock or in cash, the last close judged or its state, and the unseen count. Simulated trades never count on the Plans badge.
- **The bot's page:** the fact line, the two lines, what it holds, every simulated trade with the next day's open, the server's comparison and notes verbatim, the rule, the adapted note, Stop and Delete (each confirmed). Opening it marks trades seen.
- **States:** not yet judged ("It first judges at the close on Mon, Dec 28, 2026", the date from the server), waiting on a late price, paused (the server's reason), stopped, the limit (the server's 402 text), switched off (503), no network.
- **Sample account:** one bot with five trades, the last unseen; `-demoPaperBotsNone`, `-demoPaperBotNew`, `-demoPaperBotPaused`, `-demoPaperBotsOff`; `-demoPaperBot <id>` opens a bot's page (sample-bot-nvda, sample-bot-new, sample-bot-paused).
- Every sentence with a money figure is laid out with `WordFlowText` (K4), so "$10,489" never splits across lines.

## Layout

```
apps/ios/
  Livermore.xcodeproj             the app target; open this in Xcode
  App/LivermoreApp.swift          the app target's only file
  LivermoreKit/                   Swift package — all of the app's code
    Sources/LivermoreAPI/         client generated from openapi.json
    Sources/LivermoreKit/         everything that isn't a screen:
      AppSession, APIFailure        session, Keychain storage, shared errors
      Research/                     research calls, QuoteStore (live prices)
      Scoring/                      the company scores (ported from the web)
      Builder/                      templates, customisation, backtests
      Strategies/                   saved strategies, positions, signals
      Actions/                      exits waiting on the user, notices
      Brokerage/                    SnapTrade link, holdings, order tickets
      Options/                      option chains, the payoff engine, plans, tickets
      Demo/                         the sample account (debug builds only)
    Sources/LivermoreUI/          SwiftUI screens, same folders
    Tests/LivermoreKitTests/      302 tests; `swift test` runs them in a second
  scripts/refresh_openapi.py      refreshes openapi.json from the backend
  scripts/gen_scoring_golden.mjs  regenerates the scoring parity fixture
  scripts/gen_templates.mjs       regenerates the strategy templates
  scripts/gen_risk_golden.mjs     regenerates the risk-preset parity fixture
```

## Build and test the package (no Xcode needed)

```bash
cd apps/ios/LivermoreKit
swift build
swift test
```

Six extra tests make read-only calls to production. They are off by default:

```bash
LIVERMORE_LIVE_TESTS=1 swift test --filter LiveAPITests
```

## The API client is generated — do not hand-write models

`Sources/LivermoreAPI/openapi.json` is the backend's own schema, and
`swift-openapi-generator` turns it into the client at build time. A field the
backend renames or retypes becomes a compile error here.

To pick up backend changes, build the file from the backend code in the same
checkout. It needs no server, and it works before the backend change is
deployed, which matters when one PR changes both sides:

```bash
uv run --python 3.12 --with-requirements apps/api/requirements.txt python apps/ios/scripts/refresh_openapi.py --local
```

Then build the app. The script writes keys in sorted order and the generated
initialisers take their arguments in that order, so never edit the file by
hand: a hand-merged block compiles until the next refresh reorders it.

CI runs the same script with `--check` (`.github/workflows/api-contract.yml`)
on every PR that touches the backend or this file. It fails when the file no
longer matches the backend for the paths the app uses, and names what
differs. A backend change the app does not call is ignored.

Always use the script, never a plain download. FastAPI writes every optional
field in a form the generator silently drops; the script rewrites them (559
fields at the time of writing) and `OpenAPISchemaTests` fails if that step is
skipped.

To call a new endpoint, add its path to
`Sources/LivermoreAPI/openapi-generator-config.yaml`. Only listed paths are
generated.

## The company scores are a port — keep them in step with the web

**The company page no longer shows the scores** (2026-11-17: facts, not
assessments). `StockScoring` and its parity tests stay in the package for
the screens that may use them.

The website computes Asset health, Valuation and Market trend in the browser
(`apps/web/src/lib/evaluation/scoring.ts`); there is no endpoint for them.
`StockScoring.swift` is a line-for-line port, held to the original by
`StockScoringParityTests`, which replays 401 cases produced by running the
TypeScript itself.

If `scoring.ts` changes:

```bash
node apps/ios/scripts/gen_scoring_golden.mjs   # regenerate the fixture
cd apps/ios/LivermoreKit && swift test          # fails until Swift matches
```

The lasting fix is to compute the scores on the backend so there is one copy.

## The strategy templates are a copy — regenerate when the web's change

The template catalogue is data in `apps/web/src/lib/contracts.ts`
(`researchTemplates`); the backend does not serve it. The app ships an export:

```bash
node apps/ios/scripts/gen_templates.mjs           # rewrite templates.json
node apps/ios/scripts/gen_templates.mjs --check   # exit 1 if it is stale
```

`TemplateCatalogTests` checks that every exported template decodes into the
generated `StrategyJSON` type. A template run sends exactly what the web sends
(`buildStrategyFromTemplate`): the template's rules with the universe, dates
and name replaced.

Signed out, the backend allows one backtest per visitor; the app then asks
the user to sign in.

## Build the app

```bash
cd apps/ios
xcodebuild -project Livermore.xcodeproj -scheme Livermore \
  -destination 'generic/platform=iOS Simulator' \
  -skipPackagePluginValidation build
```

`-skipPackagePluginValidation` lets the command line run the OpenAPI generator
plugin without a prompt; in Xcode, choose "Trust & Enable" the first time.

The project uses a file-system-synchronised `App/` group, so files added to
that folder join the target without editing the project file. Nearly all code
belongs in `LivermoreKit/` instead.

## Known limits

- **Strategies are built from the website's templates, then changed.** The
  website's signal composer (build a rule from individual signals) is not in
  the app. A strategy composed there appears in the app, is tracked, and can
  be acted on; it can be re-tested here only if it uses nothing this build
  lacks a type for.
- **One rule's numbers are editable.** Templates carry a single rule; a
  saved strategy with several shows the first.
- **Orders are market orders, good for the day.** The backend also accepts
  limit orders; the ticket does not offer them yet.
- **The brokerage sign-in returns to the website**, not to the app (the
  backend builds the return address from a site path, deliberately). The user
  taps Done on the in-app browser and the app re-reads the link.
- **The Financials tab depends on backend PR #376.** Until it is deployed
  the app shows the annual figures with a notice. It covers companies that
  file 10-Q and 10-K with the SEC; it has no segment, customer-concentration
  or filing-text data.
- **The entry and exit test uses daily highs and lows.** It cannot see the
  order of moves inside a day, which is why a day touching both levels is
  counted as stopped.
- **A strategy page shows its signal and positions, not the web's intraday
  chart or trade log.**
- **Supply chain shows the summary and chokepoint tests only**, not the
  supplier and customer graph.
- **The price chart asks for six years of daily history**
  (`PriceHistory.yearsKept`): the longest range and the plan test read five.
  A backend older than 2026-11-20 ignores `start` and sends everything, which
  the app handles; it is just a bigger download. Fetched once per symbol per
  launch.
- **A company looked at in the last five minutes opens from memory**
  (`RecentValues` on `AppSession`): no skeleton and no request. The backend
  keeps a company page for ten minutes itself, so a second request in that
  time could only return what the first did. Signing in or out clears it.
- **The market strip shows index ETFs** (SPY, QQQ, DIA, IWM), not the indices
  themselves, and says so.

- **Google sign-in refuses an address whose account has a password and has
  never used Google** (the backend's rule; the website's Google sign-in links
  such an account instead).
- **No Sign in with Apple.** The App Store requires it alongside Google
  sign-in; it needs an Apple Developer account.
- **Sessions last 30 days.** The backend's token refresh endpoint is
  server-only, so an expired token signs the user out.
- **No push notifications.** They need an Apple Developer Program membership
  and a device-registration endpoint on the backend.
