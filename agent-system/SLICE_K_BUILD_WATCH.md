# Slice K build watch (research agent)

The plan is `docs/RESEARCH_AGENT_PLAN.md` §9b-3. This file is the record of
what the planner decided, reviewed and merged while running Slice K.

## The appointment

Jimmy, 2026-12-27, about 8:58pm PST, in Chinese: "从现在开始你开始自动制作K的
所有slice，直到完工为止，中间你可以直接做决策，你来扮演评估和merge的决策人，
具体的工作交给builder，如果卡额度了，就停下来等refresh，你可以自己开新builder，
使用opus 5.5 model；明确吗？与此同时，记录work log和中间你做的决策。"

In English: from now on the planner runs all of Slice K to completion; it may
decide along the way; it is the one who evaluates and merges; the work itself
goes to a builder; if usage runs out it stops and waits for the refresh; it
may start new builders on Opus 5.5; and it keeps the work log and a record of
its decisions.

What the planner takes this to cover:
- Merging Slice K pull requests (K0 to K5) after review, without Jimmy naming
  each one. Nothing outside Slice K. The docs PR #399 still waits for him.
- Deciding scope, defaults and copy inside Slice K.
- Starting builder sessions on Opus 5.5.

What it does not cover, and stays Jimmy's:
- Anything that writes to production by hand (the clean-up SQL from #455, any
  rebuild of stored rows). The planner prepares and Jimmy runs.
- Railway variables and feature flags. Secrets.
- Anything that costs money beyond normal use; he is told at once.
- K5's personal question, which needs him signed in.

The planner still does not write application code. It addresses Jimmy as
"Mr Gu" while this appointment lasts.

## Decisions

| # | When (PST) | Decision | Why |
|---|---|---|---|
| D1 | 12-27 8:56pm | The bot judges once per trading day, after the close | Jimmy: "收盘后判断" |
| D2 | 12-27 9:00pm | K1 is built in parallel with K0 by a second builder | They touch different files (filings reader and company page against indicator providers); K0 is already under way |
| D3 | 12-27 9:05pm | Merge K0 although a saved strategy may flip and e-mail its owner on the first run after deploy | The flip is the corrected signal; holding back a correct fix to avoid a true notice would be worse. Affects only strategies with a range or volume rule on a stock that split inside the rule's look-back. Told to Jimmy |
| D4 | 12-27 9:05pm | Accept, and log, that a backtest ending before a later split has dollar volume off by that split's ratio | Ratios are unaffected; runs normally end today; not worth holding K0 |
| D5 | 12-27 9:12pm | K0b: one small PR for volume always in today's shares and for the preview route returning 1,936 sessions for `days=2000` | Both are two-line faults found in review; the builder was idle |
| D6 | 12-27 9:20pm | K2 has no language model. The way in is a sentence with slots, four rules, one stock each | The no-LLM parser reads "only hold NVDA while" as ticker ONLY; the LLM parse routes are public and uncapped; LLM state on production is unconfirmed |
| D7 | 12-27 9:20pm | K2 uses the engine's own types (`moving_average_filter`, `moving_average_crossover`, `rsi_mean_reversion`, `breakout`), no stop fields | `custom_build` under-warms a 200-day average; stop fields are accepted and ignored by the engine |
| D8 | 12-27 9:20pm | Entitlements unchanged in K2: a signed-out visitor keeps one run, then a sign-in prompt | Who gets how much for free is pricing, which is Jimmy's |
| D9 | 12-27 9:20pm | K2 lives on the company page's Price section, as new screens. The app keeps two tabs; the old strategy screens stay unlinked | The two-tab shape was a deliberate revamp decision and a test guards it |
| D10 | 12-27 9:20pm | The honest figures are computed once on the server (a `summary` block), not on each client | So web and phone can never disagree |
| D11 | 12-27 9:20pm | K3 gets its own job and its own table; it does not build on the 22:00 UTC signal cron | That cron runs each strategy on its stored end date, so its signal does not move past the save date; its "return since publish" appears never to be written (read from code, not executed) |
| D12 | 12-27 9:20pm | K3 fills at the close of the session the rule changed on, as the backtest does, and stores the next session's open beside it to show what a real order placed after the close would have got | The bot and its backtest must agree by construction; the difference must be visible, not hidden |
| D13 | 12-27 9:20pm | K3 notices are in-app only at first. E-mail is behind a flag that is off; push is not built | No push exists in backend or app (needs Jimmy's Apple developer setup); signal e-mails are held behind a flag for legal review, which is his to lift |
| D14 | 12-27 9:20pm | K3: sign-in required to deploy; three bots per user for now | Needs a user to own the account; the number is a placeholder Jimmy can change |
| D15 | 12-27 9:20pm | K3 is split: K3a (backend: tables, ledger, daily job, routes) goes to the K1 builder when K1 is done; K3b (the phone) goes to the K2 builder after K2 | The backend does not depend on K2's screens; at most two builders at once, to spare usage |
| D16 | 12-27 9:20pm | A page for Jimmy, `agent-system/SLICE_K_FOR_JIMMY.md`, in Chinese, lists what only he can do | Jimmy: "我需要做的事情log下我明天早上来查看" |

## Reviews and merges

### K0, #456: indicators on split-adjusted prices and volume

Reviewed at e0ae29b, merged 2026-12-27 9:05pm PST as `f20f03f`.

- Cause, as the builder traced it: `price_bars` keeps raw prices beside the
  adjusted close, and four readers took raw columns (the preview route, the
  engine's custom rules, the screener snapshot, the built-in breakout type).
- Planner's checks: full suite 3,683 passed. A hand-built series with a
  10-for-1 split, a 4-for-1 split and a 2% dividend, through all 93 locally
  computed indicators: 92 equal the clean series' answer (the other,
  `analyst_rating_change`, is not price-derived); on raw prices 76 were
  wrong. A stock with no split or dividend is unchanged.
- Engine version is now 2026.12.27. The screener snapshot rebuilds itself at
  23:00 UTC; nothing to rebuild by hand.
- Also in it: the preview route's `days` now counts trading days.
- Not verified: the first 22:00 and 23:00 UTC runs after deploy.

### K0b, #457: volume in today's shares; the preview route's `days`

Reviewed at eeda01a, merged 2026-12-27 9:14pm PST as `27d2df4`.

- `get_price_frame` now carries the product of splits after the frame's end,
  so a backtest that ends before a later split has volume on today's basis
  like its prices. One extra indexed query per call.
- The preview route counts back `days` sessions on the market calendar.
- Planner's checks: read the diff; full suite 3,685 passed; required checks
  green. Not checked on production (the first is not visible from outside;
  the second will be seen on the next preview call).

### K1, #458: the filings finding. First review at 4ac1963: sent back, 2026-12-27 9:30pm PST

The builder's score: for figures that do not grow with the business
(margins, shares of revenue, day counts, debt and net cash against assets,
the share count), the gap from the same quarter a year earlier plus how far
outside the prior eight quarters' range, over that range. Lead at 1.0 or
more; a straight-line trend scores 0.71.

Planner's check: ran it over the SEC's live facts for 41 large companies.
20 lead, 20 "nothing", 1 no page (FedEx). The four hand-picked leads hold
and Costco says nothing. Faults sent back:
1. JNJ leads with "operating cash flow was 36.76 times net income" (26.58):
   a ratio over a near-zero denominator. The fact is net margin 0.8% against
   21.5%.
2. A routine share-count change leads: Disney on 4.2% fewer shares; Oracle on
   5.8% more, above free cash flow at −110.5% of revenue.
3. A small move in a very steady margin outranks a large one in a less steady
   margin: Meta leads with gross margin 79.3% against 82.0% over operating
   margin 20.1% against 40.1%.
4. Two date styles and two minus signs on one card.
5. Exxon returns no candidates; asked why.
Phone card read at normal and largest text from the PR's screenshots: holds.

### K1, #458: second review at 15bc146: passes, waiting for the iOS checks (9:40pm PST)

Re-ran the 41 companies: Johnson & Johnson now leads with net margin 0.8%
against 21.5%; Meta with operating margin; Oracle with free cash flow; Disney
says nothing. The four hand-picked leads are unchanged and Costco says
nothing. 19 lead, 21 nothing, 1 no page. Backend 3,690 and phone 522 pass
on the planner's machine. Exxon still has no candidates and so no card;
accepted for now.

### K2, #459: test a rule. First review at a494977: four small changes (9:45pm PST)

The planner fed the real production result saved at 8:41pm into the new
summary: every figure matches (2,341,269 and 1,803,234; −41.8% and −66.3%;
17 trades, 8 and 9; median −1.4%; two best trades 73% of the growth; in cash
since 2026-11-04). Backend 3,693, phone 530. Sent back:
1. "Years the rule trailed" said 7 of 11 on the real result; three of them
   are years fully in the stock, behind only by the 0.1% in costs. Honest
   count is 5.
2. Two yearly rates in one response (the summary's 64.4% against the
   engine's 64.6%).
3. The summary runs inside every one-stock backtest, the nightly cron's too,
   and must not be able to fail one.
4. A money figure breaks after its "$" at the largest text size.

| Decision | |
|---|---|
| D17 | K3a (the bot's backend) sent to the K1 builder at 9:40pm PST, before K1's merge: different files |

### K2, #459: second review at 66da181: passes, waiting for the iOS checks and for K1 (9:55pm PST)

On the real production result the summary now gives the engine's yearly
rates (64.6% and 60.7%), "lower in 5 years, level in 3" of 11, and the rest
unchanged. Backend 3,697 and phone 530 pass on the planner's machine. It
cannot merge until K1 is on main: both edit the package's resources line,
the demo transport, the company page and the API file. The builder merges
main into it after K1 lands.

| Decision | |
|---|---|
| D18 | K4 (the indicator scan) sent to the K2 builder at 9:55pm PST: backend first on a branch from main, the phone part after K2 is on main |
| D19 | K4 counts rarity in separate earlier runs, not percentile alone; unusual = at least this extreme on no more than 5% of days and in no more than 12 earlier runs (the builder may argue the numbers) |
| D20 | K4 ignores a bounded indicator at its limit and any volume reading on a half-day session; it must be able to say "nothing is unusual today" |
| D21 | K4 always shows what followed earlier runs beside the same figure for any day, and says "too few earlier cases to say anything" under 5 runs |
| D22 | Jimmy signed in to production on the planner's simulator (iPhone 17e) at about 9:50pm PST so K1, K2, K3 and K5 can be checked on his account overnight. The planner views those screens and may deploy one paper bot; it places no order and changes no plan, setting or broker link |

### K3a, #460: the paper bot's backend. Review at e70732d: passes, one addition (10:05pm PST)

- How it gets the holding: the builder moved the engine's "weights for the
  test period" step into its own method, which `run` and the bot both call,
  so a bot's holding on a session is the last row of a backtest ending then.
  `run(persist=False)` stores no row.
- Planner's probe, independent of the engine: 12 stored sessions with a
  10-for-1 split and a dividend, a holding series chosen by hand, judged in
  two stages, each stage twice. Final value 10,943.993 by hand and in the
  ledger; held line 11,450.00 both ways; value continuous across the split;
  the second run of each stage judged nothing; next open recorded per fill.
- Full backend suite 3,726 passed on the planner's machine.
- Sent back for one thing: a switch (`paper_bots_enabled`) so the nightly job
  and new deploys can be stopped without a deploy.
- Not verified: Postgres (CI's job covers table creation); anything on
  production.

| Decision | |
|---|---|
| D23 | K3a: a sale's cost is 0.1% of the proceeds (checkable against the fill), not the engine's 0.1% of the previous close's value; the 0.0076% gap is stated on the detail page |
| D24 | K3a: class shares with a dot (BRK.B) cannot run a bot for now; the symbol test is strict because the calendar helper reads BTCUSD as US |
| D25 | K3a gets a switch, default on, that Jimmy can turn off on Railway |
| D26 | K5 is split. K5a (to the K1 builder): remaining performance obligation read from filings and offered to K1's ranking; the company's earnings release found in the SEC feed and linked with its date. No figures parsed from release text and no model: reading the release's words is the engine's job (J1), not Slice K's |
| D27 | K5b, the personal question, will be a card on the company page for a stock the user holds, built from holdings and the Your trading record, shown only in the app. Not briefed yet |

### K4, #461 (draft): the indicator scan's backend. Review at cd22cb6: sound, four small changes (10:05pm PST by the clock)

- 14 candidates; stochastic, stochastic RSI and Williams %R left out because
  they sit at their limits; unusual = at least this extreme on no more than
  5% of days and in no more than 12 earlier runs.
- Planner's check on Nvidia's real closes (2,000 sessions): as of 2026-12-24
  nothing is unusual and the last unusual day is Dec 23; distance from the
  200-day average −28.2% on 5.5% of days with 3 earlier runs, equal to the
  planner's own calculation. As of 2026-12-15 three readings are unusual and
  each is marked "too few".
- Sent back: one reading per family in the three shown (on Dec 15 all three
  were the same fact); "today" replaced by the as-of date; plain words for
  the oscillator; one minus sign.
- Only close-based readings were checked on real data; range and volume ones
  rest on the builder's tests.

### K1, #458: merged 2026-12-27 10:33pm PST as `f14e505`

Reviewed at 15bc146. GitHub's package tests, Postgres smoke test and API
agreement passed. Its simulator build sat queued on GitHub for an hour and
never started; the planner built that head locally with the workflow's own
command (Xcode 27.2), which succeeded, and merged on that.

| Decision | |
|---|---|
| D28 | For Slice K, the Linux checks must pass on GitHub. For the two iOS checks the planner accepts its own local `swift test` and the workflow's build command at the exact head when the hosted job has not started within 15 minutes; the hosted run on main stays as the backstop. Reason: the macOS queue held one build for an hour, and four branches were queued behind it |
| D29 | The K4 scan's plain-word phrases for RSI, ADX and band width are accepted as built; they are long and Jimmy may want them shorter |

### K1 checked on production and on a phone build, 10:35pm PST

Production: the leads for CRM, NVDA, AAPL, MSFT equal the hand-picked ones;
COST says nothing; JNJ and META as corrected; 0.24 to 0.71 s. Phone build of
main, signed in as Jimmy, Salesforce: the card is first in Financials and
correct. Fault found: at normal text size the sentence breaks after a "$".
Assigned to the K4 PR (one shared unbreakable-money view).

### K2, #459: merged 2026-12-27 10:53pm PST as `adaa3b4`

At ab22e1f (main merged in): K2's own change line for line what was
reviewed at 66da181; backend 3,726, phone 532, simulator build passed on the
planner's machine; Linux checks passed on GitHub; hosted iOS jobs not started
15 minutes after the push (D28).

### K3a, #460: verified at f1d4a9c, waiting for one more merge of main

Own code identical to the reviewed ee26d2a; backend 3,758, 219 routes, phone
522, simulator build passed. Conflicts with main in the API file after K2
landed.

### K2 checked on a phone build against production, 10:55pm PST, signed in as Jimmy

NVDA, above its 200-day average, default ten years (2016-12-28 to
2026-12-24): $687,137 under the rule, $529,230 held; largest falls −41.8% and
−66.3%; 17 finished trades, 8 gained, 9 lost; median −1.4%; two best trades
65% of the growth; lower in 5 of 11 years, level in 3; in cash since
2026-11-04. Consistent with the run saved at 8:41pm where the periods
overlap. It stored one backtest row under Jimmy's user.

| Decision | |
|---|---|
| D30 | "Test a rule" and the K4 card move up the Price section, to just under the chart and setup. At the bottom it takes four screens of scrolling to find, and it is the clearest difference Livermore has |

### K3a, #460: merged 2026-12-27 11:03pm PST as `d9dd9f7`

At d467dcf (main merged in twice): own code line for line what was reviewed;
backend 3,770, phone 532, simulator build passed on the planner's machine;
both Linux checks passed on GitHub. Not verified: any bot on production (no
way to deploy one until K3b is on the phone).

### K5a, #462: review at d3de42c: passes, needs main merged in (11:02pm PST)

Planner ran the reader live against the SEC for six companies. RPO: CRM
$65.3B (1.42 years of revenue), MSFT $683B (1.87), ORCL $638B (7.2), NVDA
$3.9B (does not lead); COST and AAPL tag none. Release found for all six with
its Exhibit 99.1: CRM 1 day before its 10-Q, MSFT the same day, ORCL 1, NVDA
22, COST 6, AAPL 1. Leads unchanged. Backend 3,738, phone 522, build passed.
Seen in the data, not acted on: MSFT's RPO went from $398B to $631B in the
quarter to 2025-12-31, ORCL's from $138B to $455B in the quarter to
2025-08-31; neither leads now because the jump is more than a year old.

| Decision | |
|---|---|
| D31 | K3b (the bot on the phone) goes to the K1 builder, who built its backend. Bots are created only from K2's result screen; they live in the Plans tab in their own section "Paper bots · made-up money", absent when there are none; unseen simulated trades show on the bot's row and are not added to the tab's badge, which is for real reminders |
| D32 | The deploy sheet states: made-up money; judged after each close at the closing price; a real order after the close would get the next open; in-app only; at most three |

### K4, #461: merged 2026-12-27 11:22pm PST as `5d9c949`

At 6b3cde7: the scan's backend line for line the 5323fc9 reviewed (one
reading per family, dated nothing-unusual line, plain words, one minus
sign); the phone card and reading screen read from the PR's screenshots;
backend 3,785, phone 538, simulator build passed on the planner's machine;
both Linux checks passed on GitHub. Also in it: one shared view that keeps a
money figure on one line, used by K1's card, K2's outcome line and K4; and
the K4 card with the "Test a rule" row moved up the Price section (D30). A
fixed line under "What followed": it is not a forecast and the cases overlap.

| Decision | |
|---|---|
| D33 | K5b ("this stock and you") goes to the K2/K4 builder. A card on the Price section, only for a signed-in user who holds or has traded the stock: share of the account first, cost against price, the prices they set, their own record with the stock. Facts with dates only; nothing about tax, account type or horizon unless the data is there; no word that judges the size of a position; the data never leaves the app or enters a log, an event or a fixture |
| D34 | K5b must not trigger a fresh broker read when a company page opens; it shows the read time it has and says when that is over a day old |

### K4 checked on production and on a signed-in phone build, 11:29pm PST

Route, Nvidia, all 27 years of stored bars: as of 2026-12-24 nothing is
unusual, last unusual 2026-12-22; 28.2% below the 200-day average, at least
this far below on 11% of days since Nov 2000 in 16 earlier runs; 0.2 s. With
`as_of=2026-12-15`: volatility 134% a year (1.8% of days, 5 runs) and the
12-day average 10.4% below the 26-day (1.8%, 9 runs, the two distance
readings listed under it). Phone: the card sits under the chart and setup
card with "Test a rule" beneath it.

### K5a, #462: verified on a local merge with main; waiting for one push

Git merges it cleanly with main after K4. On that merged tree: backend
3,809, phone 538, simulator build passed; backend code as reviewed. The API
file could not be confirmed locally (the planner's machine disagrees with CI
on main itself), so the builder merges main and GitHub's check decides.

### K5b, #464: "You and {stock}". First review at df5d5b8, 11:40pm PST

Phone only; no backend change (the builder's report found every figure
already served). Phone 547 and the simulator build pass on the planner's
machine. The card reads as briefed in the PR's demo screenshots. Sent back
for placement: it sat above the chart and pushed it a screen down; it goes
directly under the chart. The planner will run the head signed in as Jimmy
against production before merging.

| Decision | |
|---|---|
| D35 | K5b may read the trading record once per app session (shared with "Your trading"), for signed-in linked users only, without holding up the page. On a server-cache miss that is one broker positions read and a sync-time write |
| D36 | K5b sits directly under the chart, not above it |
| D37 | Confirmed missing and therefore unsaid on the card: tax lots, account type, anything about tax, dated purchase lots, the horizon |

### K5a, #462: merged 2026-12-27 11:38pm PST as `68f587b`; checked on production 11:40pm

At ac2ea02 the tree was file for file the merge the planner had tested;
GitHub's API-agreement and Postgres checks passed on the real merge.
Production: RPO for CRM $65.3B (1.42 years of revenue, +9.7% on a year),
MSFT $683B (1.87, +71.6%), ORCL $638B (7.2, +21.9%), NVDA $3.9B; none for
COST. Release link and day count for all five (1, 0, 1, 22, 6). Leads
unchanged; 0.2 to 1.1 s.
Observation left for Jimmy: MSFT's RPO up 71.6% on a year does not lead,
because the jump is three quarters old and sits inside its own eight-quarter
range. That is K1's rule working as written; whether a large one-year move
should rank higher is a product choice.

### K5b, #464: merged 2026-12-27 11:43pm PST as `cae188e`

Checked before merging, on a build of the PR head merged with main, signed in
as Jimmy against production. Nothing from his account is recorded here.
- A stock he holds: the card is under the chart with each line the brief
  asked for that the account has data for, and the broker read time.
- A stock he has never held: no card.
- Phone 547 passed and the build succeeded on that merged tree.
Not verified on real data: the kept-plan line and the record block (the stock
checked has neither); the two-account case.
Seen, not chased: a stray dot in the masked account label, from the app's
existing account-name rule.

**A slip of the planner's own rule.** D28 says the Linux checks must pass on
GitHub before a merge. #464 was merged while its Postgres smoke test was
still queued. The PR changes no backend file, and backend-ci on main at
cae188e passed at 11:47pm, so nothing was harmed, but the rule was not
followed. From here the merge command is gated on the check's result.

**A second slip.** The planner's first draft of this entry copied details of
Jimmy's account into the repository's docs; the permission check refused the
commit, rightly. Account details stay out of files, logs and messages.

### K3b, #463: merged 2026-12-28 12:02am PST as `312efee`

At 14a845f (contains main cae188e): backend 3,813, phone 561, simulator build
passed on the planner's machine; GitHub's API-agreement and Postgres checks
passed, and this time the merge command ran only after they did.

### A paper bot is running on production (deployed 2026-12-28 12:05am PST)

From a phone build of main, signed in as Jimmy: AAPL Price, "Test a rule on
AAPL", default rule (above its 200-day average), ten years ($57,195 under the
rule against $128,900 held; 26 trades, 10 gained, 16 lost; lower than holding
in 8 of 11 years: the rule lost to holding here, and the screen says so).
Then "Run this rule as a paper bot", $10,000. The server answered "Deployed.
It first judges at the close on Mon, Dec 28, 2026." Plans shows the section
"PAPER BOTS · MADE-UP MONEY" with the bot at $10,000, in cash, not yet
judged. Apple is above its 200-day average, so the first judgement should
buy at Monday's close. A check is scheduled for 3:47pm PST.
Also seen on that build: K5a's row on Apple's Financials, "The company's
release, Nov 2, 2026 · 1 day before its 10-K".

### A defect found in K4 on production, 12:04am PST: sent to its builder

"AAPL closed 10.8% above its 200-day average ... It has been at least this
far below on 46% of days": the two sentences contradict. The side is taken
against the indicator's own median while the word assumes the value's sign
(the planner's reading, not traced). A fix PR was asked for.

| Decision | |
|---|---|
| D38 | The bot left running on Jimmy's account is AAPL, not NVDA as first said: Apple is above its 200-day average so the first close should produce a simulated buy to check, where an NVDA bot would sit in cash and show nothing |

### K4 wording fix, #465: merged 2026-12-28 12:14am PST as `c99ffa1`; live 12:15am

Cause, as the builder confirmed: the side is taken against the indicator's
own median while the words assumed the value's sign; an unusual reading
could carry the contradiction too, not only the two "always" rows. Fix: the
second sentence now says "at or below this" or "at or above this" for every
candidate, and the side words are deleted. Planner's checks: its own made-up
stock that usually sits far above its average and is now slightly above
reads coherently; backend 3,817, phone 561, build; both Linux checks passed
on GitHub before the merge. Production now reads "AAPL closed 10.8% above
its 200-day average ... It has been at or below this on 46% of days".

## Slice K: every pull request is merged (2026-12-28 12:14am PST)

K0 #456, K0b #457, K1 #458, K2 #459, K3a #460, K4 #461, K5a #462, K3b #463,
K5b #464, K4 wording #465. `main` is `c99ffa1`.
Still open inside Slice K: the paper bot's first judgement after Monday's
close (check scheduled for 3:47pm PST). The planner's authority to merge
covers Slice K only and has nothing left to merge.

## The queue for after Slice K: handed over 12:16am PST

The closed-day guard and BTCUSD: brief sent to the K2/K4 builder. It is not
Slice K: the PR is opened and waits for Jimmy to name it.

## Found while mapping K2 and K3 (2026-12-27, read from code at f20f03f, not executed)

Outside Slice K. Reported to Jimmy; not assigned.

- The 22:00 UTC signal cron runs every saved strategy on its stored
  `end_date`; nothing moves it forward, so the "current signal" is as of the
  day it was saved while being stamped with today's date
  (`jobs/signal_cron.py:127-150`, `price_data_service.py:133`).
- `_update_live_perf` treats curve points as dicts or numbers; they are
  objects, so it appears to raise, swallow the error and write nothing
  (`signal_cron.py:550-560`).
- The cron stores a full `backtests` row per strategy per night, runs at
  weekends, and counts saved screens as errors.
- `GET /api/backtest/{id}` and `GET /api/robustness/{run_id}` need no
  sign-in: anyone with the id can read the result.
- Any non-empty `template_id` skips the run, universe and history caps on
  `POST /api/backtest/run`; the server has no list of real templates.
- The scheduler starts in every process with no leader lock; two replicas,
  or the overlap during a deploy, run every job twice.
- No push notification code exists, in the backend or the app.

## Holiday bars: cleaned up by Jimmy (2026-12-27, evening)

Recorded from Jimmy's report; the planner did not connect to production.
- He deleted, by a targeted statement, the 59 US stock and ETF rows dated
  2026-12-25 with source `alpha_vantage` (AAPL, MSFT and SPY among them). A
  read-only check afterwards found none left in that scope.
- The wide script from #455 (`apps/api/scripts/closed_day_bars.sql`) was not
  run: its "no dot in the symbol means a US listing" test also matches
  BTCUSD, which trades every day. It should not be used as written.
- Other dates in the history have not been fully checked.
- Queued by Jimmy ("把BTCUSD守卫的修复交给builder, 等到K完全完成之后"): hand the
  fix to a builder AFTER Slice K is completely finished, not before. The
  fault: the runtime guard added in #455 uses the same test, so
  BTCUSD's weekend and holiday bars are now refused. The planner missed this
  in review (it checked only the symbols named in the repository).

## Queue for after Slice K is complete

1. The #455 guard and BTCUSD (above). One small PR: the closed-day guard must
   apply only to symbols known to follow the US exchange calendar, not to
   every symbol without a dot. Code only; no production data touched.

## The closed-day guard fix, #466 (not Slice K): reviewed 2026-12-28 12:24am PST, waits for Jimmy

At f606284. The guard now asks `follows_us_calendar(symbol, days)`: the name
first (a plain-letter symbol of six or more letters is not a US listing;
GCUSD and BZUSD are listed), then the bars (three or more distinct weekend
bars in the batch or the store mean it trades outside the US calendar). An
unclassifiable symbol is treated as US. `closed_day_bars.sql` is deleted.
Planner's checks: read the diff; 17 symbol and date cases by hand, all as
intended; backend 3,825 passed. BTCUSD's refused bars since #455 are inside
the compact fetch window and return on the next read; no production action.
Trade-offs to tell Jimmy: three stray weekend rows would switch a US share's
guard off; the paper bot's pattern still passes five-letter round-the-clock
codes to its metadata check. The planner has no authority to merge it.

- 2026-12-28 15:41 PST. **Paper bot's first judgement: passed.** Seen on the
  signed-in simulator against production. The bot judged the Dec 28 close,
  found its rule true and bought at that close; the fill equals the close from
  `/api/company/AAPL/trend` (also above that route's 200-day average), shares
  equal (start minus cost) over the close, cost is 0.1% of the money moved, and
  the held comparison starts from the same close. "Against the backtest" says
  it needs two judged sessions and shows no figure. This was Slice K's last
  open check.
