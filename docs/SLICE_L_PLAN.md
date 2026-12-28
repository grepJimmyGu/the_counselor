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

### L2 — "Unusual today" on Today (backend job, then phone)

One line between the Ask bar and the tiles:
"2 of your 12 stocks have something unusual today: AAA, BBB."

- Computed **after the close by a job**, never when Today opens. The scan and
  the filings finding do not depend on the user, so the job computes once per
  symbol over the union of all followed and held symbols and stores one row per
  symbol and session. Today reads the stored rows for the user's symbols in one
  call.
- Tapping a symbol opens **the stock's answer screen**: the stored finding and
  scan drawn at once as cards (no model call, no wait), Ask's paragraph above
  them when Ask is on and the user has questions left, and the "Test a rule"
  action. It is never a dead end when Ask is off or the daily limit is reached.
- When nothing is unusual the line says so with the date. It does not
  disappear.

Done when: Today's first paint is no slower (measure before and after); the
line's count matches the two routes for every one of his symbols on one
session; a symbol added during the day shows "checked after today's close".

### L3 — The stock page gives up its three cards (phone)

Removed: the unusual lead card at the top of Financials (K1), the scan card
under the chart on Price (K4), and the "Test a rule" button under it (K2).
The rule-test screen itself stays; only its entry moves to L1 and L2.

Order matters: **L3 ships with or after L1 and L2**, so the three are never
unreachable. Until Ask is on in production, L2's answer screen is the only
way in, which is why it must work without the model.

### L4 — Today from "Prices you care about" down (phone)

| Now | After |
|---|---|
| Plan prices, hand-added prices, then every followed and held stock | **Only rows that carry a price**: a kept plan's entry or a price added by hand |
| A stock with two plans is two rows | One row per stock, the nearest price shown, "2 plans" on the row |
| A plan row opens the plan; other rows open the stock | **Every row opens the stock.** The plan is in Plans and on the stock's "You and {SYMBOL}" card |
| Three plain rows, "Show all" | Five rows, nearest first, "Show all" |
| Recently viewed chips at the bottom | Shown under the search field when it is focused |

Today then reads: Market today, Ask, Unusual today, Your stocks, Prices you
care about, Where money moved. Each stock appears once per section and no
stock is listed twice for the same reason.

## Defaults the planner chose (say so if any is wrong)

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

## Order and size

L1 backend → L1 phone and L2 job in parallel → L2 phone → L3 and L4 (phone
only, can be one PR each). Five PRs. L4 does not depend on the others and can
go first if Jimmy wants the Today clean-up sooner.
