# Slice L — the three findings move into Ask, and Today is reorganised

Written 2026-12-28 07:10 PST by the planning session. **A plan, not started.**
No builder has been assigned and nothing here is covered by the Slice K merge
appointment. It needs Jimmy's go-ahead before any code.

## What Jimmy decided (2026-12-28)

After installing `main` (`c99ffa1`) on his phone:

1. The three findings built in Slice K (the filings finding, the indicator
   scan, the rule test with its paper bot) should not live on the stock page.
   They belong in the stock conversation agent.
2. Today gets a line that scans his stocks and leads into that agent.
3. The paper bot is started from the agent; the list stays in Plans.
4. **The stock page does not keep its cards.** (He overruled the planner's
   suggestion to leave them.)
5. Today's content from "Prices you care about" down is confusing and should
   be cut down and reorganised.

He also found that tapping a row in "Prices you care about" opens a plan, not
the stock. That is how it was built on 2026-12-06 (#424): a row that carries a
kept plan's entry price links to the plan.

## What is true today (checked 2026-12-28 on `main` and on production)

- **Ask is off on production.** The phone shows "Ask isn't switched on yet".
  `ASK_ENABLED` defaults to false and `ASK_MODEL` is empty by default; both are
  Railway variables and Jimmy's to set. **Nothing in this slice is visible
  until he does.**
- Ask is one question, one answer: no history, no tools, nothing about the
  user is sent. It gathers "items" (news, a move, closes, a sector row), sends
  them with the question, and refuses to show a reply whose numbers are not in
  an item it cites (`services/ask/retrieve.py`, `prompt.py`, `check.py`).
  Limits: 20 questions a user a day, 2,000 across all users.
- The three findings are already routes: `/api/company/{s}/filings` (lead,
  also unusual, nothing unusual), `/api/company/{s}/signal-scan`, and the
  backtest summary behind the rule test.
- Today, top to bottom: Market today, Ask bar, Your stocks (tiles), Prices you
  care about (plan prices, then hand-added prices, then every followed or held
  stock, three shown and "Show all"), Where money moved, recently viewed.
- Every followed stock appears twice: as a tile and again as a row under
  Prices you care about, with the same move.
- A stock with two kept plans appears as two rows.

## The design

### L1 — Ask answers with the computed findings (backend, then phone)

Two new item kinds for a question about one stock, built from the existing
services, not from new arithmetic:

| Item | From | What the model is given |
|---|---|---|
| `finding` | `filing_financials.rank_unusual` | the lead (metric, latest, a year earlier, the eight-quarter range, filing date) or "nothing unusual", with the period |
| `scan` | `signal_scan` | each unusual indicator, how rare, the earlier cases and what followed at 20 and 60 sessions against the baseline; or "nothing unusual", with the date |

The existing check already holds: a number in the reply must be in an item it
cites. The "used" list on the phone names the filing and the date, as it does
for news now.

The rule test is **not** sent to the model. A rule needs numbers the user
chooses, and a backtest takes seconds. Instead the answer about a stock carries
a "Test a rule on {SYMBOL}" action that opens the existing rule-test screen,
and that screen keeps its "Deploy as a paper bot" step. So the path is: ask
about a stock, test a rule, deploy a bot, see it in Plans.

Done when: for NVDA, CRM, MSFT and one stock with nothing unusual, the answer's
figures match the two routes exactly; a stock with no filings page still
answers from the rest; the reply is refused when it carries a number not in an
item; no route is slower than today when Ask is off.

### L1b — Ask leads with prepared questions (phone, small backend)

Jimmy, 2026-12-28: the user should not be left to ask whatever comes to mind.
Ask must show which questions to ask and, with a sample, what each one returns.

Ask opens on **four prepared questions about one stock**, not on an empty field:

| Prepared question | Answered from | Needs the model |
|---|---|---|
| What is unusual in {SYMBOL}'s latest filing? | the filings finding | no |
| Is {SYMBOL}'s price doing anything unusual? | the indicator scan | no |
| Would a simple rule have beaten holding {SYMBOL}? | the rule test, then "Deploy as a paper bot" | no |
| Why did {SYMBOL} move today? | news and the day's move | yes |

- The first three are answered by the computed cards, so they are instant, do
  not count against the daily limit and work while Ask is off. The model's
  paragraph is added above the cards when it is available.
- **The sample:** under each prepared question, one real, dated answer for one
  well-known stock, taken from the stored results of the nightly job (L2), for
  example the S&P 500 stock with the strongest finding that day. A real result
  with its date, never an invented one.
- The stock is the one the user came from (a stock's page, a card on Today). On
  Today's Ask bar with no stock chosen, the user picks from their own stocks
  first.
- Typing a question stays, as a secondary "Ask something else" line under the
  prepared questions.

Done when: a first-time user reaches a computed answer in two taps from Today
without typing; each sample shows its stock and date and matches the route.

### L2 — The nightly job behind "unusual today" (backend)

- Computed **after the close by a job**, never when Today opens. The scan and
  the filings finding do not depend on the user, so the job computes once per
  symbol over the union of all followed and held symbols (plus the S&P 500 for
  the samples) and stores one row per symbol and session. Today reads the
  stored rows for the user's symbols in one call.
- Where it shows: a mark on the stock's card on Today (L4) and one summary line
  above the list, "2 of your stocks have something unusual today". When nothing
  is unusual the line says so with the date.
- Tapping the mark opens Ask for that stock with the matching prepared question
  already answered.

Done when: Today's first paint is no slower (measure before and after); the
marks match the two routes for every followed symbol on one session; a symbol
added during the day shows "checked after today's close".

### L3 — The stock page: the three cards go, an Ask row comes (phone)

Removed: the unusual lead card at the top of Financials (K1), the scan card
under the chart on Price (K4), and the "Test a rule" button under it (K2).
Added in their place: one row, "Ask about {SYMBOL}", that opens the four
prepared questions for this stock. It carries a mark when the nightly job found
something unusual. This is the page's one path to the deeper features.

**L3 ships with or after L1b and L2**, so the three are never unreachable.

### L4 — Today: one list, each stock once (phone)

Jimmy, 2026-12-28: each stock appears once; tapping it opens the stock's page;
a price you care about is a line inside that stock's card, present on some
cards and absent on others. Simple, and it should lead to the deeper features
and to Ask.

"Your stocks" (the tiles) and "Prices you care about" become **one list,
"Your stocks"**, one card per followed or held stock:

| On every card | Only when it applies |
|---|---|
| Symbol, price, today's move, the month line | **A price you care about:** "Entry $138.81 · $0.24 below", the nearest one when there are several, with "2 plans" |
| | **Unusual today:** a mark that opens Ask for this stock |

- Tap the card: the stock's page, always. Tap the mark: Ask.
- Order: unusual today first, then cards with a price, nearest first, then the
  rest by the size of today's move. Six shown, "Show all".
- "Add" stays on the section header: add a stock, optionally with a price.
- Swipe actions stay: remove a followed stock, stop watching a price.
- Recently viewed moves under the search field when it is focused.

Today then reads: **Market today, Ask, Your stocks, Where money moved.**

Removed from Today: the tile block and the separate "Prices you care about"
section. This changes existing screens; Jimmy asked for it.

## Defaults the planner chose (say so if any is wrong)

0. The tile block is removed, not kept beside the list. "Each stock once"
   rules out showing both.
1. Ask stays one question and one answer. A running conversation with history
   is a later slice: it changes what is stored and what is sent.
2. Nothing about the user is sent to the model, as now. The "You and {SYMBOL}"
   card stays on the stock page and is not an Ask item.
3. The "You and {SYMBOL}" card (K5b), the RPO row and the earnings-release
   line (K5a) stay on the stock page. They were not among the three.
4. The website is not touched.
5. No push notification for "unusual today": there are none in the app yet and
   they need Jimmy's Apple developer account.

## What only Jimmy can do

- Set `ASK_ENABLED=true` and `ASK_MODEL` on Railway. Each question is one paid
  model call; the limits above cap it at 2,000 a day across all users.
- Say whether the 20-a-day limit should be different once Ask carries the
  findings.

## Order and size (revised 07:20 PST after Jimmy's two points)

L4 → L1 backend → L2 job → L1b phone → L3. L4 goes first: it depends on nothing
and the marks are added to its cards when L2 lands.

## Order and size (first draft, superseded)

L1 backend → L1 phone and L2 job in parallel → L2 phone → L3 and L4 (phone
only, can be one PR each). Five PRs. L4 does not depend on the others and can
go first if Jimmy wants the Today clean-up sooner.
