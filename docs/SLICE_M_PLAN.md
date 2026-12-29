# Slice M: Ask, third pass

Written 2026-12-28 15:28 PST by the planning session, from Jimmy's message the
same afternoon. Slice L is on main at `f585bdf`; this builds on it.

## What Jimmy asked for (his words, shortened)

1. Open questions about financial figures, price and technical indicators, and
   the data Livermore holds "can be answered and calculated", e.g. "is MSFT free
   cash flow declining" should pull the free cash flow figures and answer.
2. "Would a simple rule have beaten holding X": the default test should not be
   ten years, because ten years of a stock price is mostly a rise. Focus on the
   most recent 12 to 18 months. "Change the numbers" also needs a choice of
   period.
3. The Ask layout is overwhelming. Emphasise the key information, show only the
   hook, and invite the user to ask or tap to see more.

"Fix until it's all delivered."

## What is true today (read from main at `f585bdf`)

- Ask sends the model six kinds of item: news, today's move, 30 closes, the
  sector fund, the filing finding (`f1`), the scan (`x1`).
- `f1` carries only what the filings route calls unusual: the lead figure by
  quarter and up to two more. Free cash flow is in
  `FilingAnalysisResponse.quarters[i].values` and in `metrics`, but unless it is
  the lead it never reaches the model. So "is MSFT free cash flow declining"
  gets "the items don't answer this". That is the cause of item 1.
- `x1` carries only indicators that are unusual today. An ordinary reading
  ("what is NVDA's RSI", "is it above its 200-day average") is not sent.
- The model may only repeat numbers that are in an item (`check.py`). It cannot
  calculate. So every calculated figure has to be computed on the server and
  sent as part of an item.
- The rules table (`services/classic_rules.py`) runs "up to ten years ending on
  the last completed session" and stores one table per symbol and session.
  `RuleTestView` uses ten years unless a table row hands it a period. Nothing
  lets the user pick.
- Ask on the phone: four prepared questions with a sample under each; answers
  are the full finding cards (filings card, scan card with every reading, the
  five-row rules table with values, trades, falls and sources) or a 120-word
  paragraph with its list of sources.

## M1. Figures and indicators the model can be asked about (backend)

Two new sources on the fixed menu in `services/ask/understand.py`, and what the
understanding step returns grows by one field.

**`figures` → item `q1`.** For a question about a company's reported numbers.
The understanding step also returns `metrics`: up to four keys chosen from a
fixed list, which is the `FilingMetric` keys of the filings route with their
labels (the prompt lists key and label; a key not on the list is dropped). No
key chosen for a figures question means the route's standard set (revenue,
operating margin, free cash flow, net cash). For each metric the item carries,
all computed on the server from the filings route's own values:

- the figure for each quarter shown, oldest first, with period end and filing
  date of the latest;
- for each quarter, the change from the same quarter a year earlier (in the
  metric's own `change_kind`);
- the trailing four-quarter total for flow figures (unit `usd`, not balance
  sheet), latest and a year earlier, and the change between them;
- how many quarters in a row the figure has fallen (or risen) against the same
  quarter a year earlier, and where the latest sits among the quarters shown
  (highest, lowest, or its rank);
- the metric's `note` when the route has one (for example a one-quarter event).

When the company does not report a chosen metric, the item says so by name.

**`indicators` → item `t1`.** For a question about price, trend or a technical
indicator. One item with, as of the last stored close:

- the close, the 52-week high and low with their dates, and the return over 1,
  3, 6 and 12 months and since the start of the year;
- every indicator the scan computes (all of `signal_scan`'s candidates, not only
  the unusual ones): its value, which side it is on, and the share of days in
  the stock's own history at or beyond it;
- the 20-, 50- and 200-day averages and the close's distance from each.

Each number computed once, by the code that already computes it (`signal_scan`,
`technical_read`); no second definition of RSI or of an average.

**Rules for both.**

- General questions ("anything new about X") keep returning `sources: []`, which
  now means all eight. A specific question names its sources as today.
- Still facts and dates only: the answer prompt is unchanged about
  recommendation and prediction. "Is free cash flow declining" is answered with
  the figures and the direction, never with what it means for the price.
- The number check must not get looser. `q1` and `t1` add many numbers, and the
  check was already loose for big items (recorded under Slice L). In this PR the
  check is made per cited item: a number in the paragraph must appear in an item
  the answer lists under `used`, not in any item sent. The PR states, measured
  on its fixtures, how many of the integers 0 to 100 pass before and after.
- Time: both sources read stored rows and the filings route's own cache; they
  join the concurrent fetch with the same 8-second limit. `ask_timing` gains the
  two names.
- `looked_at` names the two new sources in plain words ("MSFT's reported
  figures, 12 quarters to Sep 30, 2026").
- ETFs and symbols without filings: `q1` is absent and `looked_at` says why.

**Also in this PR, for M3:** the answer gains `headline`, one sentence of at
most 20 words that answers the question, written by the model under the same
number check; the paragraph's limit drops from 120 words to 70. Old phone
builds ignore the new field.

**Tests:** the understanding step picks `figures` and the free cash flow key
for "is MSFT free cash flow declining" (fixture reply); `q1` arithmetic against
a hand-worked fixture (trailing totals, year-on-year, runs); a metric the
company lacks; `t1` values equal the scan's and `technical_read`'s for the same
bars; the per-item number check rejects a number that exists only in an uncited
item; a general question fetches all eight.

**Checked on production by the planner after merge:** one question, "is MSFT
free cash flow declining", figures compared with `/api/company/MSFT/filings`.
One more for `t1` only if the first leaves it in doubt (D11: questions cost the
account's daily allowance).

## M2. The rule test looks at the recent past (backend, then phone)

**Backend.**

- `POST /api/classic-rules` takes an optional `period`: `6m`, `1y`, `18m`,
  `3y`, `5y`, `10y`. **Default `18m`.** The table ends on the last completed
  session and starts that long before it (calendar months back, then the first
  session on or after).
- Indicators are warmed up on bars before the start, as now, so a 200-day rule
  has a value on the first day of an 18-month table. When the stored history is
  too short to warm up, the start moves forward and the response says so, as
  now.
- Storage is per symbol, session and period (`classic_rule_tables` gains
  `period`, unique with the other two; existing rows are ten-year tables).
  Same access rules as today: signed out reads stored tables only.
- The response carries `period` and the list of periods offered, so the phone
  does not hard-code them.
- The count line and every row state the dates, as now. A rule with no trade in
  the period says "No trade in this period" instead of a value equal to cash,
  and is counted in the line as neither above nor below.
- Golden fixtures: the existing 23-strategy fixture is untouched; a new one
  pins an 18-month table.

**Phone.**

- The third question's table opens on 18 months, with the period shown in its
  title line and a row of period choices under it (the ones the server offers).
  Changing it re-asks the server.
- `RuleTestView` ("Change the numbers") gains the same period choice, beside
  the rule's numbers. Opened from a table row it starts on the table's period;
  opened anywhere else it starts on 18 months. Ten years stays available.
- The question's sample text and the fixture change to an 18-month table.
- Copy never says a rule "works": values, dates, trades, time in the market.

## M3. Ask shows the hook first (phone)

One rule for every answer in Ask, computed card or model paragraph:

**Collapsed (what is shown first):** the question as asked; one headline
sentence in the largest type on the screen; at most one supporting figure or
one small chart; one date line ("As of the close on Dec 24"); then actions.
Nothing else. On an iPhone 17e at default text size a collapsed answer takes
no more than half the screen.

**Actions under it:** "Show the details" (opens the full card that exists
today, unchanged, in place or as a sheet), and up to three follow-up questions
as tappable rows. Follow-ups are fixed per kind of answer and only ever offer
what the server can do:

| Answer | Headline | Follow-ups |
|---|---|---|
| Latest filing | the lead finding's sentence, or "Nothing unusual in {quarter}." | "How have the main figures moved?" (figures), "Open the filing" |
| Price today | the top unusual reading's sentence, or "Nothing unusual at the close." | "How rare is this?" (details), "Where is it against its averages?" (indicators) |
| Rules table | the count line ("2 of 5 published rules ended above holding…") | "See all five", "Try another period", "Change the numbers" |
| Model answer | `headline` from the server | "What Livermore looked at ({n})" collapsed, then two prepared questions for the same stock not yet asked |

**Opening state:** the four prepared questions as plain rows; the sample under
each is cut to one line. The "Doesn't use one of your questions" note appears
once for the group, not per row.

**Earlier answers** in the same visit stay collapsed as one line each (question
and headline); tapping reopens.

Nothing is removed from the app: every figure shown today is still one tap
away. The stock page's "Ask about {SYMBOL}" row and Today are not changed.

**Checked by the planner on the real account:** each of the four questions and
one typed question, collapsed and expanded, at default and at the largest
accessibility text size; first paint of Today not slower than main.

## M4. The grid comes back to Today (phone, first)

Jimmy, 2026-12-28 15:27: "where is my grid chart, I want that back!!"

The grid is the tile block (the treemap of the user's stocks sized and coloured
by today's move). Slice L4 (#468, `6d57344`) removed it together with
`TileBlock`/`Tile`, `TileLayout`, `TileText`, their tests and the screen-height
tracking. That removal was the planner's reading of "each stock should appear
once"; it was wrong to take the grid with it.

- Restore the block as it was on main before `6d57344` (from git history, not
  rewritten): same layout, same sizing rule (about a third of the visible
  height, never over half), same text thresholds, same tests, a tile opens the
  stock's page.
- Place: where it was, above "Your stocks". Today reads Market today, Ask, the
  grid, Your stocks, Where money moved.
- The "Your stocks" list from L4 stays as it is. The grid is the picture, the
  list is the detail; a stock is in both, as Jimmy now wants.
- The "something new" marks stay on the list only.
- First paint of Today measured against main with `-measureFirstPaint`; the
  grid must not make it slower than it was before L4.

## Defaults I chose (say so if any is wrong)

1. Default period **18 months**, not 12: a 200-day rule has very few trades in
   12 months. Periods offered: 6 months, 1, 1.5, 3, 5, 10 years.
2. The rule test opened from anywhere now starts on 18 months too, so two
   screens never disagree on the default.
3. Calculations are done on the server and sent as figures; the model does not
   do arithmetic. That keeps the "every number comes from an item" rule.
4. The model picks which reported figures a question is about from a fixed
   list; it cannot ask for anything outside it.
5. Follow-up questions are fixed lists, not invented by the model.
6. Paragraph limit 70 words (was 120), plus a 20-word headline.
7. Model answers still cost one of the account's daily questions; the two
   computed answers and the rules table still do not.

## Order and who builds

| PR | What | Builder |
|---|---|---|
| M4 | the grid back on Today | phone, first |
| M2a | classic-rules period, default 18 months | backend |
| M1 | `q1`, `t1`, `metrics`, per-item number check, `headline` | backend |
| M2b | period choice in the table and in "Change the numbers" | phone, after M2a |
| M3 | collapsed answers, follow-ups, opening state | phone; the model headline after M1 |

Each PR: base `main`, branch from `origin/main`, its own worktree, the
pre-push checklist, `openapi.json` refreshed by the script when a route
changes. Review and on-device checks by the planner as in Slices K and L.

## Not in this slice

ETF coverage; the watchlist reaching the server; the Ask daily limit; web.
