# Slice L — the three findings move into Ask, and Today is reorganised

Written 2026-12-28 by the planning session; last revised 07:30 PST.
**Jimmy said go on 2026-12-28: "写进计划，然后就开始实施吧，直到做完为止".**
Builders implement; the planner writes the plan, reviews every PR and merges
it. **Merge appointment, Jimmy, 2026-12-28 07:40 PST: "是的，Slice L 也由你评审后
合并，和K一样".** Same terms as Slice K: Slice L PRs only; no production writes
by hand, no Railway variables, no secrets; #399 and #466 still wait for him to
name them; the appointment ends when Slice L is done.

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

Later the same morning he added:

6. Ask must lead with prepared questions and show a sample of what each
   returns; the user is not left to ask at random.
7. On Today each stock appears once; tapping it opens the stock's page; a price
   you care about is a line inside the stock's card.
8. Rule testing should offer classic combinations the market already uses, and
   the user should not try them one by one.
9. Ask turned on in production (he set the Railway variables and got answers on
   his phone), and "anything new about Google" came back with nothing. It
   should be smarter.
10. His one worry: too much background data to process. See "Data budget".

## What is true today (checked 2026-12-28 on `main` and on production)

- **Ask was off on production at 07:08 PST** (the phone showed "Ask isn't
  switched on yet"). Jimmy then set the Railway variables and reported answers
  on his phone the same morning. The planner has not re-checked it.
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

### L0 — Ask understands the question before it fetches (backend)

**Symptom:** "anything new about Google" answers that there is nothing new.
**Cause, reproduced locally with `find_subject`:** the subject is found only
from an upper-case ticker or the company's registered name. "Google" and
"Facebook" are neither ("Alphabet" and "GOOGL" both resolve), so no stock is
found, only market news and sector rows are gathered, and the model truthfully
says the items do not mention Google. The production log of his question was
not read.

**Change:** two steps instead of one.

1. *Understand.* The model is given the question only and returns JSON:
   the stock or stocks it is about (ticker), and which sources to fetch from a
   fixed menu (`news`, `move`, `closes`, `sector`, `finding`, `scan`). The
   ticker is accepted only if it is in the known list; anything else falls back
   to today's `find_subject`.
2. *Answer.* As now: only from the fetched items, every number checked against
   an item the reply cites.

Unchanged: nothing about the user is sent; no tools are given to the model; a
reply that fails the check is not shown.

When nothing answers the question, the reply says what was looked at and the
phone offers the stock's prepared questions. Never a bare "nothing".

Cost: two model calls a question instead of one. The first is short (the
question in, under 100 tokens out). The daily limits count questions, not
calls, and stay as they are.

Done when: "Google", "google", "Facebook", "GOOGL", "Alphabet" and "the
company that makes iPhones" resolve to the right stock; a question naming no
stock still answers from market news; a made-up ticker from the model is
refused; the existing Ask tests pass unchanged except where this contract
changes, and each such test says so in its docstring.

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

### L5 — Classic rules, all run at once (backend, then phone)

Jimmy, 2026-12-28: offer the classic combinations the market already uses; the
user should not try them one at a time.

The answer to "Would a simple rule have beaten holding {SYMBOL}?" becomes a
table: **every classic rule, run over the same ten years, all shown, the losers
included.** "8 published rules on NVDA, Dec 2016 to Dec 2026: 2 ended above
holding, 6 below." The user tests nothing by hand and never sees only the best
one, so there is no picking the winner after the fact.

| Rule | Logic | Source to verify before building |
|---|---|---|
| Trend filter | hold while above the 200-day average | Faber 2007 (built) |
| Golden cross | 50-day above 200-day | classic (built) |
| Pullback in an uptrend | above the 200-day average and 2-day RSI under 10: buy; close above the 5-day average: sell | Connors & Alvarez 2008 |
| Turtle breakout | new 55-day high: buy; new 20-day low: sell | Dennis / Eckhardt |
| Squeeze breakout | band width at a six-month low, then a close above the upper band | Bollinger |
| 12-month momentum | hold while the 12-month change is positive | Moskowitz, Ooi, Pedersen 2012 |
| Trend strength and direction | ADX above 25 and +DI above -DI | Wilder |
| MACD with a trend filter | above the 200-day average and MACD above its signal line | common practice |

**The list above is from the planner's memory. The builder checks every rule's
numbers against its source and records the citation, or drops the rule.** A
rule the engine cannot express exactly is dropped, not approximated.

Each row: the rule in one sentence, what $10,000 became against holding, the
largest fall against holding's, trades, and time in the stock. Tapping a row
opens the existing rule-test screen for that rule, where the numbers can be
changed and a paper bot deployed. The four rules already on that screen stay.

Where a rule groups with others, the grouping is the catalogue's existing
`IntentGroup` (Jimmy's taxonomy). No new taxonomy.

First step for the builder: prove the engine's multi-rule path
(`custom_build`, entry plus exit) end to end for one rule and **time it**.
That number decides the caching below.

Done when: every rule's result matches a hand-run of the engine for three
stocks; the table shows all rules or says which could not run and why; it
opens in under a second from the stored result.

## Data budget (Jimmy's worry: too much background processing)

Nothing is computed for the whole market.

| What | When | For which stocks |
|---|---|---|
| Filings finding, indicator scan | after the close, by a job | stocks any user follows or holds, plus a fixed list of about 20 well-known names for the samples |
| The same, for any other stock | when first asked, then kept for that session's day | that stock only |
| The classic-rules table | when first asked, kept until the next close | that stock only |

So the nightly job grows with the number of distinct followed stocks, not with
the market. Each builder reports the measured time per stock and the rows
written per night in the PR, and the job logs both as a WARNING-level line so
it shows in production logs.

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

- Railway variables (`ASK_ENABLED`, `ASK_MODEL`, the limits). Done for
  `ASK_ENABLED` on 2026-12-28.
- Say whether the 20-a-day limit should change once Ask carries the findings.

## Order and who builds

| Step | What | Builder |
|---|---|---|
| L4 | Today as one list | phone |
| L0 + L1 | Ask understands, then answers with the findings | backend |
| L2 | the nightly job and its stored rows | backend |
| L5 backend | classic rules, timed, stored per stock | backend |
| L1b + L5 phone | prepared questions, samples, the rules table | phone |
| L3 | stock page: three cards out, "Ask about {SYMBOL}" in | phone |

L4 and L0+L1 start together: they share no files. L3 is last so the three
findings are never unreachable.
