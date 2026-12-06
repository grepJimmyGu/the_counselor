# Revamp plan — iOS first

**Status:** plan agreed with Jimmy across 2026-12-01 → 2026-12-03. Nothing is
built. Written by the planning session; executing sessions build from it, one
small PR per item in §6, and Jimmy merges by naming the PR.

**Scope decided:** the iOS app first. The website follows only after Jimmy has
seen the iOS version, and gets its own plan then. The backend work here is
shared, so it is written to serve both.

**What this is:** a restructure of what the product does and how you move
through it. It is not a visual refresh. Jimmy's rule for the build: keep the
existing UI/UX layout; add to existing screens before adding new ones.

**Decided 2026-12-05, after the plan was opened:**

- **Existing saved strategies are retired for now** (was Q1). The app stops
  showing strategies saved from templates and the positions tracked on them.
  Nothing is deleted on the backend.
- **Push notifications wait** for the Apple Developer account (was Q4). The
  first testable version reminds through the in-app "Needs you" list and
  email, during regular market hours.
- **Setup defaults must each come from a named, published trading method, and
  stay configurable** (was Q5). The numbers in §4 do not all meet that yet;
  §4 says which do.
- **Priority: a workable version Jimmy can test**, ahead of completeness.

**Prototype Jimmy validated:** <https://claude.ai/artifact/CXHPLCmLEfaJQxMokfz5W5>
(private to Jimmy's account). Its source is in
[`docs/revamp-prototype/Main.dc.html`](revamp-prototype/Main.dc.html): use it
for copy, screen order and arithmetic. Every company and number in it is made
up. It was never opened and checked by the session that wrote it.

---

## 1. The goal, in Jimmy's words

> the user should be able to use app quickly check on stock profile, calculate
> entry and exit price trigger based on proved methodology … and come up with
> an automated trading strategy that user can turn on to receive notification
> for execution in another app.

Three standards for every loop:

- **(a) Clear value.** Each loop has one goal, one path, guidance and the
  right tools.
- **(b) Lean.** Anything that does not serve the loop leaves the main paths.
- **(c) Few, guided strategies.** A handful of setups split into short-term
  and long-term, each walked through, instead of a gallery of 19 templates.

And three for a setup:

- **Provable on history.** Any setup can be backtested on the stock.
- **Configurable and transparent.** The user sees the indicators used and
  watched, and can change their numbers.
- **Impact estimate.** A loss and a win estimate, in the user's own size.

"Proved" needs care. The source playbook
(`General_Trading_Playbook.md`, in Jimmy's Downloads, not in the repo) says its
own parameters are untested hypotheses. The app may say "from a named method,
tested on this stock's history". It may not say "proven".

**Livermore never places an order.** A plan is saved, monitored and reminded.
The trade happens in the user's broker app.

---

## 2. The four loops

| Loop | Goal | Path |
|---|---|---|
| **1. Browse** | Find stocks worth planning a trade on | Market: where money moved between sectors, top and bottom stocks, your own stocks nearest an entry → company page |
| **2. Plan** | Leave with entry, wrong-at price, size and exits worked out by a named method | Company page → Plan a trade → direction, horizon, setup → the trade in numbers → backtest → save |
| **3. Act** | Never miss the planned trade; execute it elsewhere | Trade now (numbers recalculated from the price now, open the broker app) or Trade later (turn on a monitor; get reminded) |
| **4. Review** | One place for every plan and its state | Plans: reminders that need you on top, then each plan as draft / watching / in a trade / closed |

### Navigation

| Today (5 tabs) | After |
|---|---|
| Research · Strategies · Agent · Actions · Account | **Market · Plans**, plus an Account button at the top right of both |

- Planning is a flow entered from a company page. It is not a tab.
- Reminders sit at the top of Plans under "Needs you"; the Plans tab shows the
  count. There is no separate alerts tab: Jimmy judged it and Account too thin
  to be tabs.
- Search, watchlist and recently viewed, today on the Research tab, move to
  Market. **Not yet designed** — see open question Q9.

---

## 3. What each screen is

### 3.1 Market (new screen; replaces the Research tab's market strip)

Top to bottom:

1. **For you / Whole market** switch. "For you" means followed sectors plus
   the watchlist.
2. **Ready to plan.** A sideways row of the user's stocks (watchlist and
   followed sectors) ordered by distance to an entry trigger, each showing the
   setup and the distance. Tapping opens the company page.
3. **Where money moved, last 5 weeks.** One row per sector, one block per
   week, coloured from money out to money in, with the 5-day return at the
   end. Followed sectors first under "For you". Tapping a row opens a one-line
   reading, that sector's stocks as tiles, and Follow / Stop following.
4. **Today's movers** as bars: gains to the right, losses to the left, scoped
   to "For you", the whole market, or the tapped sector.
5. "How do I read this?" — one tap, plain words, and it says the view
   describes the past.

Money flow is the existing Chaikin Money Flow (20 days) in
`market_pulse_service.py`. The blue-to-orange scale is deliberate: the app's
gain and loss colours are reserved for gains and losses (`Theme.swift`).

### 3.2 Company page — layout unchanged, five entry points changed

Jimmy's instruction: keep the page exactly as it is. Only what leads into a
removed or moved feature changes.

| # | Where | Today | Change |
|---|---|---|---|
| 1 | Bottom bar, main button | "Test a strategy" → template gallery | Becomes **"Plan a trade"** |
| 2 | Bottom bar, second button | "Trade" → in-app order ticket | Removed |
| 3 | "More on", third row | "Options" → options builder | Removed; options are chosen inside the plan |
| 4 | Price tab, under the entry and exit test | "Backtest a strategy with this stop and target" and "Buy at your broker" | One button, **"Plan a trade with these levels"**, which opens the plan on "Your own levels" with the three prices carried over |
| 5 | Price tab, last card | "Decide yourself" / "Let a rule decide" | Card removed |

Everything else stays: header, price, day range, the Financials / Price tabs
and every section in them, News & sentiment, Supply chain, the watchlist star.

### 3.3 Plan a trade — built on the three existing builder screens

The app already has set up → Settings → Backtest → save
(`TemplateSetupView`, `StrategyCustomizeView`, `BacktestResultView`). The plan
reuses that layout.

**Screen 1, "Plan a trade"** (the set-up screen's shape: "How it works",
"Set it up", Run backtest in the bottom bar)

- Two switches at the top, embedded, not steps: **I think it goes up / I think
  it goes down**, and **Short-term / Long-term**.
- **Setup list** for that pair. Each is checked against the stock today and
  marked Available or Not set up, with the missing condition named. A setup
  that is not set up cannot be chosen. "Your own levels" is always available.
- **How it works**: the rule in a sentence, then "What Livermore watches" —
  each indicator with its current value.
- **The trade**: entry trigger, wrong-at price, risk per share (1R); Shares or
  Call option (Put only, on the down side); size; the exits as prices.
- **Set it up**: test period, and the Settings row.

**Screen 2, "Settings"** (the existing sections, same order)

- **Money**: account value from the linked broker; costs as today.
- **The rule**: a stepper per indicator number. Changing one changes the entry
  and wrong-at prices, shown underneath, and what the backtest runs. For "Your
  own levels" the three prices are edited here.
- **Risk level**: Lower / Medium / Higher, now meaning 0.5% / 1% / 2% of the
  account at risk on the trade.
- **Exit plan**: the exits as prices. For own levels, "My target" or
  "30 / 30 / 40".

**Screen 3, "Backtest"** (the existing result screen; Save in the bottom bar)

- **The numbers**: trades, winning trades with the break-even rate beside it,
  average win and average loss in R, the result per trade.
- **At your size**: loss if the stop is hit (arithmetic, known in advance; a
  gap can make it larger), the average past winner and the per-trade result in
  dollars (a record, not a forecast).
- A plain warning when the trade count is small.
- Year by year, the trade log and "Settings used", as today.

### 3.4 Act

After save, "What next?" offers two things:

- **Trade now.** The numbers are recalculated from the price now. A card shows
  what to enter at the broker (buy, limit, stop, first target, at risk), an
  "Open <broker>" button, "I placed it", and "Skip this trade, keep the plan".
- **Trade later.** Turn on a monitor: remind when the stock reaches the entry
  trigger, during regular hours or at any hour. The reminder carries entry,
  size and the wrong-at price. After the user records the entry, each exit is
  reminded too.

### 3.5 Plans

"Needs you" (reminders waiting) on top, then every plan with its state and one
line: draft, watching, in a trade, closed. Opening a plan returns to it.

### 3.6 Account

A short list behind the top-right button: brokerage (read-only link),
followed sectors, reminders, password and sign-in (unchanged).

---

## 4. The setups

Each setup is a condition, an entry trigger, a wrong-at level and an exit rule,
all from the stock's own daily prices. Short-term reads 10 to 20 days;
long-term reads the 50-day, 200-day and 12-month figures.

Jimmy gave permission to propose these numbers for his review and saw them in
the prototype. **They are defaults, adjustable in Settings, and none has been
backtested as a set.**

### Where the numbers came from

Jimmy asked on 2026-12-05. The honest account:

| Number | Source | Standing |
|---|---|---|
| Breakout: 20-day high in, 10-day low out | The repo's existing `trend-following` template, which cites Donchian and Covel's *Trend Following* | From a published method |
| Rebound: 20-day bands, 2 deviations | The repo's existing `bollinger-mean-reversion` template, which cites Bollinger (2002) and Connors & Alvarez (2009). The template's own note says the evidence is mixed and parameter-sensitive | From a published method |
| Trend: 12-month return positive | The repo's existing `time-series-momentum` template, which cites Moskowitz, Ooi & Pedersen (2012) | From a published method, but published as a monthly rule across many markets, not a single-stock entry |
| Trend: close above the 50-day high | The planning session's choice | **No source** |
| Stop at 3 × ATR(14) | The playbook, which offers it as "a candidate to test" | **Illustrative** |
| 30 / 30 / 40 at 2R and 3R | The playbook, which calls it "illustrative … not a system attributed to any one practitioner" | **Illustrative** |
| Pullback, Fade, Rally, and every down-side mirror | The planning session's choice | **No source** |

So three of the numbers trace to a published method through templates already
in the repo, and the rest do not. Jimmy's rule now: each default must name the
published method it comes from. Replacing the unsourced rows with sourced ones
is open work (Q5); until it is done, PR 2.1 builds the mechanism and the three
sourced setups only.

### Up side (shares or a call)

| Setup | Condition and entry | Wrong at | Exit | In the engine today |
|---|---|---|---|---|
| Short · **Breakout** | First daily close above the highest high of 20 days | Lowest low of 10 days | 30% at 2R, 30% at 3R, trail the rest on a close below the 10-day average | Yes: `breakout`, `entry_window` 20, `exit_window` 10 |
| Short · **Rebound** | After a close below the lower band (20 days, 2 deviations), the first close back above it | Low of the dip | Everything at the 20-day average | Bands yes: `bollinger_mean_reversion` 20 / 2. The stop and this exit are new |
| Long · **Trend** | 12-month return positive, and a close above the highest high of 50 days | 3 × ATR(14) below entry | 30% at 2R, 30% at 3R, trail on the 50-day average | Partly: `time_series_momentum` (252 days) exists as a monthly multi-stock rule. The single-stock combination is new |
| Long · **Pullback in an uptrend** | Above the 200-day average; touches the 50-day average and closes back above it | Low of the pullback | Same as Trend | No |

### Down side (a put only — there is no short-selling)

Mirror images: **Breakdown** (close below the 20-day low; wrong at the 10-day
high), **Fade** (close back below the upper band), **Downtrend** (12-month
return negative and a close below the 50-day low; wrong 3 × ATR above),
**Rally in a downtrend** (below the 200-day, touches the 50-day and closes
back below). None exists in the engine.

### Your own levels (either side)

The user sets entry, wrong-at and, optionally, a target. Exit by "My target"
(everything at that price) or "30 / 30 / 40" (targets from the entry and
wrong-at prices; trail on the 10-day average for short-term, the 50-day for
long-term). Reached from the setup list or from the entry and exit test.

### Arithmetic, from the playbook

```text
Risk budget          = account value × risk level
1R (per share)       = |entry − wrong-at|
Shares               = floor(risk budget ÷ 1R)
Targets              = entry ± 2R, entry ± 3R
30 / 30 / 40         = sell 30% of the original shares at 2R, 30% at 3R, trail 40%
Contracts (option)   = floor(risk budget ÷ (premium × 100)); the premium is the whole risk
Break-even win rate  = 1 ÷ (1 + average win in R)
Per trade, past      = win rate × average win − loss rate × 1R
```

R is fixed when the entry is recorded and is not reset when the stop tightens.
A trailing stop only ever moves in the trade's favour.

---

## 5. Requirements

Each is a behaviour a session can test. ⚑ marks one with an open question in
§9.

**Browse**
- R1. Market shows one row per sector with five weekly money-flow blocks and
  the 5-day return, and the date the data is from.
- R2. "For you" puts followed sectors first and limits the movers to followed
  sectors plus the watchlist; "Whole market" shows everything.
- R3. Tapping a sector row shows a one-line reading, its stocks, and a Follow
  control whose state survives a relaunch and a second device.
- R4. Today's movers are shown as signed bars and open the company page.
- R5. "Ready to plan" lists the user's stocks with an available setup, nearest
  the entry trigger first, each with setup name and distance. Empty state says
  why it is empty.

**Company page**
- R6. The page's layout and sections match today's except the five changes in
  §3.2.
- R7. "Plan a trade with these levels" opens the plan on "Your own levels"
  with the test's three prices.

**Plan**
- R8. Direction and horizon are switches on the plan screen; changing either
  re-lists the setups without leaving the screen.
- R9. Each setup shows Available or Not set up from the stock's own data; a
  setup that is not set up names the missing condition and cannot be chosen.
- R10. For the chosen setup the screen shows the rule, every indicator with
  its current value, the entry trigger, the wrong-at price and 1R.
- R11. Each indicator number can be changed within a stated range; the entry
  and wrong-at prices and the backtest follow the change.
- R12. With a linked broker, the screen shows shares, dollars at risk and the
  position as a share of the account, with the arithmetic in words. Without
  one, no size is shown and the prices still are.
- R13. Risk level offers 0.5%, 1% and 2%; the size follows it.
- R14. On the up side the instrument is Shares or a Call; on the down side a
  Put only. Contracts come from the same risk budget. If one contract costs
  more than the budget, the screen says so.
- R15. Exits are shown as prices with the shares at each: stop, 2R, 3R, trail
  (or the setup's own exit). ⚑
- R16. Own levels: the app refuses a wrong-at price on the winning side of the
  entry or a target on the losing side, and says why.
- R17. "Run backtest" runs these exact rules on this stock over the chosen
  period and reports trades, win rate, break-even rate, average win and loss
  in R, and the per-trade result.
- R18. With a linked broker the result also shows the loss at the stop, the
  average past winner and the per-trade result in dollars, the last two
  labelled as a record of the past. For an option, only the maximum loss and
  the breakeven are given in dollars.
- R19. Fewer than 20 trades shows a small-sample warning. ⚑ (threshold)
- R20. A plan can be saved; it then appears in Plans as a draft.

**Act**
- R21. "Trade now" recalculates from the latest price and shows the order to
  enter. No request that places an order is sent from the app.
- R22. "Open <broker>" hands off to the broker's app where the app can; the
  user returns and records "I placed it" or skips. A skip keeps the plan.
- R23. "Trade later" turns on a monitor. When the entry trigger is met, one
  reminder is produced, once, carrying entry, size and wrong-at price. ⚑
  (hours, channel)
- R24. After the entry is recorded, each exit produces one reminder with the
  shares to sell; a closed plan produces none.
- R25. A monitor can be turned off and the plan is kept.

**Review**
- R26. Plans lists every plan with its state and a one-line summary; waiting
  reminders are on top and counted on the tab.
- R27. Opening a plan shows its rules and numbers as saved.

**Lean**
- R28. The app has two tabs, Market and Plans, and an Account button.
- R29. The template gallery, the Agent tab and the in-app order ticket cannot
  be reached from any screen. ⚑ (what happens to what users already have)

---

## 6. Slices

Backend first inside each slice. One PR per numbered item. Every backend PR:
tests, Python 3.9 compatible, the static-import check, and a refreshed
`apps/ios/.../openapi.json` when an endpoint the app calls changes. Every iOS
PR: `swift test`, fixtures for `-demo` that decode through the real decoder,
and an honest "checked against" line in `apps/ios/README.md`.

### Slice 1 — Browse

| PR | Tag | What | Done when |
|---|---|---|---|
| 1.1 | backend | Weekly money flow per sector for the last five weeks, with the as-of date, on the market endpoint or beside it. Followed sectors stored per user next to the watchlist | The endpoint returns 5 values per sector in `US_SECTORS` for a known week, checked against a hand calculation on stored bars; followed sectors round-trip through the API |
| 1.2 | iOS | Market tab: scope switch, money rows, sector detail with Follow, movers bars, the help text. Search, watchlist and recently viewed move here (Q9) | R1–R4 pass against production; the Research tab is gone and nothing it offered is lost |

`Ready to plan` (R5) lands in Slice 2, because it needs the setups.

### Slice 2 — Plan a share trade, up side

| PR | Tag | What | Done when |
|---|---|---|---|
| 2.1 | backend | Setup evaluation for one symbol: for each up-side setup and its parameters, available or not, the missing condition, entry trigger, wrong-at price and the indicator values. A batch form for a list of symbols | For three real symbols the numbers match a hand calculation from stored bars; a setup that is not set up returns its missing condition, never a price |
| 2.2 | backend | Plan test: run a setup, or own levels, on one symbol with stops and targets stated in R, partial sells, a trailing exit on a moving average, and a fixed-price target. Report trades, win rate, average win and loss in R | A hand-built price series gives the expected trades and R figures; the existing 22 strategy types' results are unchanged |
| 2.3 | backend | Plan storage (symbol, direction, horizon, setup, parameters, own levels, exit model, instrument, risk level, state, recorded entry) and the account value for sizing | Create, read, update and list a plan; state changes are validated; account value comes back for a linked account and is absent, not zero, without one |
| 2.4 | iOS | The three plan screens (§3.3), up side, shares | R8–R13, R15–R20 pass; a saved plan is listed on the Strategies tab until Slice 4 renames it |
| 2.5 | iOS | Company page's five entry-point changes; "Ready to plan" on Market | R5–R7 pass; a screenshot comparison shows no other change on the company page |

### Slice 3 — Down side and options

| PR | Tag | What | Done when |
|---|---|---|---|
| 3.1 | backend | The four down-side setups in evaluation and test; an option leg on a plan (call or put, contract, premium) with contracts from the risk budget | Mirrors of 2.1 and 2.2's checks pass; the contract chosen comes from the live chain the options builder already reads |
| 3.2 | iOS | Direction switch; Call on the up side, Put on the down side, inside the plan | R14 and R18's option case pass; the old Options entry is gone and saved option plans still open |

### Slice 4 — Act, review, and the lean-down

| PR | Tag | What | Done when |
|---|---|---|---|
| 4.1 | backend | Monitor: entry trigger for plans being watched, then exits after an entry is recorded; each fires once; reminders arrive through the existing notice inbox and email with the plan's numbers | A plan whose trigger is crossed in stored bars produces exactly one notice; a second run produces none; a closed plan produces none |
| 4.2 | iOS | "What next?", Trade now with hand-off, Trade later with the monitor | R21–R25 pass; a network trace shows no order request |
| 4.3 | iOS | Plans tab with "Needs you"; two tabs and the Account button; remove the template gallery, the Agent tab and the order ticket; stop showing strategies saved from templates and their positions | R26–R29 pass; a search of the app for the removed screens finds no way in; the PR lists what a current user can no longer see or do |

Order: 1 → 2 → 3 → 4. Slice 1 can start at once. Slice 3 can be swapped with
4 if Jimmy wants reminders before puts.

---

## 7. What the backend must add or change

Listed once, because both surfaces will depend on it.

| # | Change | Today |
|---|---|---|
| B1 | Money flow per sector as a five-week history | `/api/market/pulse` gives one current value per sector |
| B2 | Followed sectors per user | Only the watchlist is stored (on the agent profile, `/api/agent/profile`). Removing the Agent tab must not remove this storage |
| B3 | Setup evaluation, single and batch | Nothing. Indicators exist piecemeal: key levels and ATR are computed on the device (`PriceModel.swift`), breakout and bands in the engine |
| B4 | Stops and targets in R, trailing exits, results in R | `ExitTier` is a percent from entry (`trigger_pct`), `sell_all` or `sell_fraction`. No trailing exit. Metrics have `win_rate`, `avg_winner`, `avg_loser` in return terms |
| B5 | Plans as stored objects with a state | Saved strategies, position states and option plans exist separately. Recommend a new table and no change to those three |
| B6 | Account value for sizing | Brokerage endpoints exist (`/api/snaptrade/accounts`, `/balance-history`). Whether they return a usable current value was not checked |
| B7 | Monitor on an entry price | Position exits are checked every 5 minutes, Mon–Fri 14:00–20:59 UTC (`monitor_active_positions`), and daily. Nothing watches an entry level. No extended-hours handling was found |
| B8 | Reminders carrying a plan's numbers | The notice inbox (`/api/me/notices`) and email exist |
| B9 | Push notifications | None. Needs the paid Apple Developer account and a device-registration endpoint. **Not in this plan's slices** |

Two things to hold to in B4: change nothing in what the 22 existing strategy
types return, and keep the existing rule for a day that touches both the stop
and a target (counted as stopped).

---

## 8. Out of scope

- The website. It keeps working as it is.
- Short-selling. The down side is a put.
- Paper trading, and a journal of realised results. Both came from the earlier
  "mobile pivot" brief; Jimmy's stated goal on 2026-12-03 does not include
  them, and he defined Review as a list of plans.
- The brief's validation steps (interviews, landing page, concierge test).
- Placing orders from Livermore, in any form.
- Push notifications, until the Apple Developer account exists.
- Backtesting options on historical option prices. A put or call plan is
  tested on the stock's move only.
- Covered calls and protective puts (Q3).
- Changes to sign-in, billing or tiers.

---

## 9. Open questions for Jimmy

- **Q1. What users already have — DECIDED 2026-12-05: retire for now.** The
  app stops showing strategies saved from templates and their tracked
  positions. Nothing is deleted. **Follow-on, not decided:** the backend still
  checks those positions and emails exit notices for them. A user would then
  get email about something the app no longer shows. Stop those notices when
  the app stops showing the strategies, or leave them? *Default if
  unanswered: leave the backend untouched and say so in the removal PR.*
- **Q2. The agent's background work.** Removing the Agent tab leaves its
  twice-hourly scan and its emails running on the backend. Turn them off, or
  leave them? *Default: leave the backend untouched and say so in the PR.*
- **Q3. Covered call and protective put.** Both need shares already held, so
  they do not fit "plan a new trade", and removing the Options row leaves no
  way to them. Drop for now, or keep reachable from a holding?
- **Q4. Reminders — PARTLY DECIDED 2026-12-05.** Push waits for the Apple
  Developer account; the first version uses the in-app list and email. **Still
  open:** "Any hour". No extended-hours price handling was found, and whether
  the current provider supplies those prices has not been checked. Until it
  is, 4.1 builds regular hours only and 4.2 does not show the "Any hour"
  choice.
- **Q5. The setup numbers — DIRECTION GIVEN 2026-12-05.** Each default must
  name the published method it comes from, and stay configurable. §4's table
  shows which do today. Open: a sourced default for the long-term entry, the
  stop, the profit-taking rule, the pullback, and the down side. The planning
  session proposes them for Jimmy's review before PR 2.1 goes beyond the three
  sourced setups.
- **Q6. Small-sample threshold** (R19): 20 trades is a placeholder.
- **Q7. Tiers.** Which plan (Scout, Strategist, Quant) gets how many plans and
  monitors? Not discussed.
- **Q8. Wording review.** The earlier brief suggested a securities lawyer look
  at how levels and estimates are framed before a public launch. The plan
  keeps the existing rules (numbers from code, describes the past, no
  recommendation) but takes no view on whether that is enough.
- **Q9. Search, watchlist and recently viewed.** They live on the Research tab
  today and the prototype's Market screen does not show them. Where on Market
  do they go?
- **Q10. Sentiment and supply chain.** Left untouched on the company page.
  Confirm they stay.

---

## 10. Traps for the building sessions

- **A removed screen is not a removed endpoint.** The watchlist is stored on
  the agent profile; the brokerage link feeds sizing and fill read-back. Take
  out the way in, not the service.
- **Say what stops working.** Jimmy's rule: do not break existing
  functionality without saying so. Every removal PR lists what a current user
  can no longer do.
- **Reachability** (backlog §5b). For each PR: what does a user tap to reach
  this, and what makes that control appear? Slice 2 saves plans before the
  Plans tab exists; 2.4 must list them somewhere real.
- **Not set up means no price.** Never show an entry trigger for a setup whose
  condition is false.
- **Two kinds of number.** Loss at the stop is arithmetic. Win rates and
  averages are a record of the past. Keep them visually and verbally apart.
- **Facts, not assumptions.** No general introductions, no invented history
  ("what history suggests" prose from the templates must not come back as a
  claim about a setup).
- **Dates stay visible** (CLAUDE.md invariant): Market's data date, the
  backtest's period, a reminder's time.
- **Sample data is labelled** in `-demo`, and the README's "checked against"
  column is kept honest.
- **The iOS contract is generated.** Regenerate `openapi.json` with the
  script; never edit it by hand.
