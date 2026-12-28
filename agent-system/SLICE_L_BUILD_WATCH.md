# Slice L — build watch

The planner's log for Slice L: the appointment, every decision, every review
and merge, and anything found on the way. Times are PST from `date`.
Plan: `docs/SLICE_L_PLAN.md`. Jimmy's page: `agent-system/SLICE_L_FOR_JIMMY.md`.

## The appointment

2026-12-28. Jimmy, in order:

- "写进计划，然后就开始实施吧，直到做完为止" (the go).
- 07:28 "是的，Slice L 也由你评审后合并，和K一样" (merge authority).
- 07:33 "继续 L 的工作，直到完成，记录需要我做的事情，和K一样的，工作留痕".

Scope: the planner decides, reviews and merges Slice L PRs; builders
implement; stop and wait if usage runs out. Not covered: anything outside
Slice L (#399 and #466 wait for him to name them), production writes by hand,
Railway variables, secrets. It ends when Slice L is done.

## Decisions

- **D1** The review rule from Slice K carries over (K's D28): the Linux checks
  must pass on GitHub; for the two iOS checks, the planner's own `swift test`
  and the workflow's build command at the exact head are accepted when the
  hosted job has not started within 15 minutes. Every merge command is gated on
  the check result (K's slip on #464 is not to be repeated).
- **D2** Two builders, the ones that built K: "IOS: Livermore" for phone steps,
  "Builder K1" for backend steps. No new builder is started while both have
  quota.
- **D3** L4 and L0+L1 start together (no shared files). L3 is last so the three
  findings are never unreachable.
- **D4** L4's five details accepted as the phone builder proposed them (see
  Jimmy's page, section 三, item 8). Added: the price line must say which kind
  of price it is.
- **D5** The classic-rules list in the plan is from the planner's memory. The
  backend builder verifies each against its source or drops it.

- **D6** A general question about a company ("anything new about X") must
  fetch every source, not the model's narrowed choice: otherwise L1's finding
  and scan are never fetched for exactly the question Jimmy complained about.
- **D7** The scan item sends each earlier case as a date only. Measured with
  the check's own walk: with the scan cited for NVDA on 2026-12-15 the item
  supported 146 values and 38 of the 101 whole numbers from 0 to 100 would
  pass the number check (CRM today: 22). Per-case figures also invite quoting
  one past case, which reads as a prediction. The plan's L1 table said "the
  earlier cases and what followed": this narrows it to the summary of what
  followed. The same weakness exists today for the 30-closes item; recorded
  under "Found outside Slice L".
- **D8** Phones already installed cannot decode an answer that cites the two
  new kinds. Accepted: the app is not in the App Store; Jimmy's phone is
  rebuilt from main after the deploy.

- **D9** #468 is not merged until (a) the list no longer reorders itself when
  the plan-only stocks' prices arrive a moment after the followed ones, and
  (b) month lines that timed out on the first fetch can be asked for once
  more: on the first launch no card drew a line for the whole session.

- **D10** L1b is split: the part that needs only existing routes starts now so
  the phone builder is not idle; samples and marks follow L2.
- **D11** Verifying Ask on production costs one of the account's 20 daily
  questions and stores the question as a chat row, as any use of Ask does. One
  question per merged Ask change, no more, and each is recorded here.

- **D12** The nightly job may top up a symbol's stored bars before scanning
  (one provider call per symbol that is behind, through the paper bots'
  existing guarded path). The plan said the job writes only its own table;
  without the top-up the evening scan reads the day before. The count goes in
  the run's log line. Jimmy is told: it costs at most one provider call per
  followed symbol per night.
- **D13** #469 is not merged until: an identifier that is not a ticker returns
  a "not checked" row instead of failing the whole request (a real account's
  holdings include one); computing on demand needs a signed-in caller (signed
  out, anyone could make the server compute and store the whole known list,
  about 90 MB a session); a 21:45 run is added beside 18:45, as the paper bots
  have 21:30; the agent profile's `watchlist` column is checked as a source.

- **D14** #470's copy "Livermore's figures, not counted." is merged as is and
  fixed in the next phone PR, not sent back: the screen works and the wording
  is one line.

- **D15** L5 adds one opt-in feature to the one engine: exit rules for
  `custom_build` (in from the entry rules until the exit rules). Without exit
  rules the engine must behave identically; the PR has to prove that with
  identical curves and trades for every existing strategy type and template.
  Rules decided: trend filter and golden cross in; the pullback rule in on the
  new feature; squeeze breakout, MACD with the trend filter, 12-month momentum
  and a plain channel breakout in only if each has a source and runs exactly;
  "Turtle" and ADX with +DI dropped. Fewer exact rules beat eight approximate
  ones. Why not just drop the entry-and-exit rules: what is left is four
  trend-following rules that move together, which is not the comparison Jimmy
  asked for. Risk taken on: a change to the engine every saved strategy uses.
- **D16** "Deploy as a paper bot" is not offered for a rule whose daily
  judgement the bot cannot replay exactly.

- **D17** The planner's design was wrong and is corrected. The plan marked a
  card for either finding. On a real account that marked 6 of 8 stocks,
  because a lead in a quarterly filing filed weeks ago (K1 finds one for about
  half of all companies) marks the same card every day. On Today a card is
  marked and counted only for an unusual indicator reading at the row's close,
  or a filing lead whose filing was filed within 7 calendar days of the row's
  session. Older filing leads stay in Ask. The mark says which: "Unusual at
  the close" or "New filing, filed {date}".

- **D18** The source standard for a classic rule is changed. The planner asked
  for author, title and year; the builder, correctly by that standard, kept
  five moving-average rules from one paper plus the pullback rule and dropped
  the golden cross. Five rows that move together are not the comparison Jimmy
  asked for. Now: a rule needs a source the builder actually read that states
  its numbers, the original or a named reference; the row says exactly what
  was read; one row per kind of rule, at most two of a kind; no padding. Asked
  for: 200-day filter, golden cross, the pullback rule, and a breakout, RSI
  30/70 and MACD-above-signal each only if a read source states it as a rule
  the engine runs exactly.

- **D19** Today asks about all of the user's cards, not only those on screen,
  so "unusual first" can bring up a stock from further down and the line's
  count is the user's real number of stocks.
- **D20** L3 starts now, before L5's table: the rule test stays reachable
  through the third prepared question, so nothing becomes unreachable.

## Log

- 06:53 Installed `main` (`c99ffa1`) on Jimmy's iPhone with `devicectl`; his
  team passed on the build command, nothing in the repo changed. The phone
  refused the remote launch (profile trust); he opened it himself.
- 07:08 Ask was off on production (phone: "Ask isn't switched on yet"). He set
  the Railway variables himself afterwards and reported answers on his phone.
  Not re-checked by the planner.
- 07:20 Reproduced locally why "anything new about Google" found nothing:
  `find_subject` resolves "GOOGL" and "Alphabet", not "Google" or "Facebook".
  The production log of his question was not read.
- 07:26 L4 handed to "IOS: Livermore"; L0+L1 handed to "Builder K1". Both
  delivered and started.
- 07:30 GitHub "failed" e-mails checked: 17 runs since last night, every
  non-successful job was a macOS job cancelled after waiting 1 to 2 hours for
  a runner (10 CodeQL Swift, 6 iOS tests, 3 iOS builds). No code failure.
  Jimmy removed Swift from CodeQL's default setup at 07:32; confirmed through
  the API (languages: actions, javascript-typescript, python).

- 07:41 #467 (L0 + L1 backend, head 93af637) reviewed: whole diff read; backend
  suite 3,843 passed; items built from production's /filings and /signal-scan
  (NVDA today, NVDA as of 2026-12-15, CRM; safe reads, 0.2 to 0.3 s each).
  **Sent back with two changes (D6, D7).** Not merged.

- 07:45 #468 (L4, head 9f103f1) reviewed: diff read; `swift test` 561 passed and
  the build succeeded locally; the build run on the planner's simulator against
  production with a real signed-in account. Correct there: one card per stock,
  two plans on one stock shown as one card with "2 plans", plan-only stocks
  have cards, every card tapped opened the stock's page, Show all and Show 6.
  **Sent back with two defects seen only on real data (D9).** Not merged.

- 07:59 **#467 merged → `7044658`** (head 2c0b0c2). Both changes checked in the
  diff; backend 3,844 passed, `swift test` 561 passed and the generic simulator
  build succeeded locally at the head; GitHub: API agreement and Postgres
  passed; the two Mac jobs had been queued 15 minutes (D1). Deployed by 08:02
  (production openapi.json shows `looked_at` and the two kinds).
- 08:03 #467 checked on production from the planner's simulator, one question
  (counts against the account's 20 a day): "anything new about Google" now
  answers about Alphabet with two news items, the day's move and the filing
  finding. The finding's two figures match `/api/company/GOOGL/filings`
  exactly. Not seen: an answer that cites the scan; a refused ticker; the
  `ask_timing` log line.
- 07:53 #468 at 797e46b re-run on the real account: first draw in settled
  order; month lines arrive about two seconds later. `swift test` 564 passed;
  build succeeded at the head and at the head merged with `7044658`.
- 08:08 **#468 merged → `6d57344`.** GitHub: Postgres and iOS package tests
  passed; the Mac build job was cancelled by GitHub after 15 minutes queued
  (`gh pr checks` prints that as "fail"; the run log shows `cancelled`, no
  failed step). My first merge command refused on that word, as gated; merged
  after reading the run.
- 08:10 `main` (`6d57344`) built and installed on Jimmy's iPhone (D8).
- 08:10 L2 handed to the backend builder; L1b first part handed to the phone
  builder (prepared questions and the computed cards from the existing routes;
  samples and Today marks wait for L2, the rules table for L5).

- 08:14 #469 (L2, head 4ca970b) reviewed: every new file read; backend 3,865
  passed. **Sent back with four changes (D13).** Not merged.

- 08:23 #469 at d266320: the four changes read correctly; backend 3,869 passed
  locally; merged with `6d57344`, `swift test` 564 passed and the build
  succeeded. **GitHub's Postgres smoke test failed for a real reason:** on
  Postgres, writing an incomplete row over a complete one returns "written"
  (`test_unusual_checks_upsert_replaces_only_an_incomplete_row`). SQLite does
  not show it. Sent back: find whether the row is really replaced or only the
  count is wrong. Not merged. This is the case the "Linux checks must pass on
  GitHub" rule (D1) exists for.

- 08:25 #470 (L1b part 1, head 6f5e074) reviewed: diff and screenshots read;
  `swift test` 565 passed and the build succeeded; run on a real account
  against production: the Ask bar opens four prepared questions for the first
  card's stock with the account's stocks above; the price question drew the
  scan's "nothing unusual at the close on Dec 24, 2026" answer, matching the
  route. Not run: the fourth question (it costs a question), signed out.
- 08:37 **#470 merged → `d7da243`.** GitHub: Postgres passed; both Mac jobs
  cancelled after 15 minutes queued, no failed step.
- 08:35 #469 at 1aa5af5: the Postgres failure was the count, not the row.
  On Postgres SQLAlchemy adds RETURNING to this insert and the driver's
  rowcount is −1, which `bool()` reads as true; the complete row was never
  replaced. Fix: count rows from an explicit RETURNING at Core level; the test
  reads the stored row after each write. The builder said its first head was
  never green on GitHub and it had not checked. Backend 3,869 passed locally;
  merged with `d7da243`, `swift test` 565 passed and the build succeeded.
- 08:44 **#469 merged → `df3e742`.** GitHub: API agreement, Postgres and iOS
  package tests passed; the Mac build job queued 15 minutes. Deployed by 08:46.
- 08:46 #469 on production, signed out, one POST with five entries: 200 in
  0.2 s; three known symbols "Checked after today's close."; a made-up
  nine-character identifier and "NOT A TICKER" each "Livermore doesn't check
  this stock."; nothing computed. No rows exist until the first run at 18:45
  New York (15:45 PST) today. **The planner cannot read production logs: the
  run's WARNING line is for Jimmy to read.**
- 08:47 L5 backend handed to the backend builder (prove the engine's entry-plus-
  exit path and time it first; verify each rule against its source). L1b part
  2 handed to the phone builder (copy fix, Today marks, samples).
- 08:47 Tried to install `df3e742` on Jimmy's iPhone: the build for the device
  could not find it (not reachable). Not installed; his phone is on `6d57344`.

- 08:50 L5: the backend builder stopped at step 1 as told. The engine's
  `custom_build` holds a position only while its rules are true; it cannot
  enter on one condition and leave on another. On ten years of synthetic bars
  the pullback rule held 159 days where the published rule holds 315. Four of
  the eight rules at most run exactly today. Decision D15 sent.

- 09:15 #472 (L1b part 2, head bf689e6) reviewed: `swift test` 577 passed, build
  succeeded; run on a real account against production. The on-demand path
  filled the rows (this writes `unusual_checks` rows on production, as the
  route is built to); marks, summary line, the mark's tap and the sample all
  work. First paint on the real account, three launches each: 2,280 / 3,082 /
  2,234 ms against 3,012 / 2,186 / 2,790 ms for main. **Sent back for D17.**
  Not merged.

- 09:26 #471 (L5 backend, head f1d2afd) reviewed: engine and schema diff, rules
  file, service and route read; backend 3,925 passed; Postgres and the API
  agreement green on GitHub. **Engine half accepted**: `hold_until_exit` runs
  only when a strategy has exit rules; a golden fixture of 23 strategies was
  captured from main before the change and matches after it (bit for bit on
  one machine, to 1 in 10^9 across machines, equal trades). **Rule list sent
  back (D18).** Not merged. Timings reported on synthetic bars: one rule 0.06
  to 0.09 s, six rules 0.4 s, a stored table 0.5 ms.

- 09:25 #472 at 67dec96: D17 is on the server in one place
  (`NEW_FILING_DAYS = 7`, `finding_is_new` in routes/unusual_today.py); the
  row gains `finding_filed`, `finding_new`, `unusual_new`; `unusual` keeps its
  meaning. Backend 3,877 passed, `swift test` 578 passed, build succeeded.
- 09:38 **#472 merged → `53ef030`.** GitHub: API agreement and Postgres passed;
  both Mac jobs cancelled after 15 minutes queued, no failed step. Deployed by
  09:39.
- 09:40 #472 on production: one POST for eight symbols, signed out, read the
  rows stored earlier: 5 "unusual" by the old meaning, 2 by the new one. On
  the real account Today reads "2 of your 8 stocks have something new: 2
  unusual at the close on Dec 24."; the mark opens Ask for that stock with the
  price question open. **Seen: the count's "8" is the cards asked about, not
  the account's 21 (D19).**
- 09:41 L3 and the D19 fix handed to the phone builder as one PR.

- 09:46 #471 at 6117a8b: five rows, one per kind, in a fixed order: close
  above its 200-day average; golden cross 50/200; 50-day breakout on closes;
  MACD (12, 26) above its 9-day signal line; pullback in an uptrend. Each row
  records what was read on 2026-12-28 and what was not (the BLL paper, Appel
  and the Connors book were not read; Sullivan, Timmermann & White was). The
  breakout's 50 is the builder's choice among the paper's ten windows, stated
  on the row. Dropped with reasons in the code: four more BLL rows, RSI 30/70
  (the source read gives levels, no rule), MACD with a 200-day filter,
  squeeze, 12-month momentum, Turtle, ADX. Rows 2 to 5 are hand-checked on
  every session in a test. Merged with `53ef030`: backend 3,938 passed, `swift
  test` 578 passed, build succeeded.
- 09:49 **#471 merged → `9a27b50`.** GitHub: API agreement, Postgres and iOS
  package tests passed; the Mac build cancelled in the queue; a CodeQL scan
  still pending (not a required check). My first two merge commands refused
  as gated (a pending CodeQL line); merged after naming the three required
  checks. After merge the api-contract check on main passed.
- 09:50 #471 on production, signed out: NVDA "Sign in to run the rules on
  NVDA."; VTI "Livermore doesn't run the rules on this stock."; 0.2 to 0.4 s;
  nothing computed. **Not checked: any computed table on real bars** (the
  route computes only for a signed-in caller; to be checked through the phone
  on a real account when the table's PR arrives).
- 09:52 Backend builder: nothing further assigned. Phone builder told the route
  is live; the table is its PR after L3.

- 09:55 #473 (L3 and the D19 fix, head cc9273d) reviewed: merged with
  `9a27b50` locally, `swift test` 581 passed and the build succeeded; run on
  a real account against production. Today: "5 of your 21 stocks have
  something new: 5 unusual at the close on Dec 24, 1 with a new filing. 6
  aren't stocks Livermore checks." The stock page has the "Ask about
  {SYMBOL}" row between the header and the tabs with the same mark; the three
  cards are gone; the rest of the page is as it was.
- 10:00 **#473 merged → `89dc85b`** at head 0151f31 (the builder merged main in; zero
  difference in `apps/` from the tree tested here). GitHub: Postgres, iOS
  package tests and the iOS build all ran and passed.
- 10:00 The backend builder removed its four merged worktrees and is idle.

- 10:01 `main` (`89dc85b`) built and installed on Jimmy's iPhone (it became
  reachable again at about 10:00).

- 10:06 #474 (L5 phone, head 09e9af6) reviewed: merged with `89dc85b` locally,
  `swift test` 587 passed, build succeeded; run on a real account. **First
  run of the five rules on real bars** (NVDA, computed and stored on
  production by asking the third question): "5 published rules on NVDA, Dec
  27, 2016 to Dec 24, 2026: 2 ended above holding, 3 below." Holding $492,826;
  200-day $639,872 (17 trades); golden cross $502,334 (4); 50-day breakout
  $163,870 (15); MACD $44,052 (102); pullback $22,275 (39 trades, in the stock
  6% of days). Cross-check of row 1 against the existing rule test's
  production result from 2026-12-27 ($687,137 against $529,230 held, from Dec
  28, 2016): same 17 trades, same largest falls (−41.8%, −66.3%), and both
  ending values differ by the same factor 0.9312, the table's one extra first
  day. Rows 2 to 5 are not cross-checked on real bars against anything
  independent; they rest on the builder's hand-check on synthetic bars. Sent
  back for the fixture and two small points (the period said twice; the rule
  test opened from a row should use the row's period). Not merged.

- 10:15 #474 at 9b11d82 (main merged in): the stored NVDA table is the -demo
  fixture (no account data in it: checked); the period is said once; the rule
  test opened from a row runs over the row's days and says so. `swift test`
  587 passed, build succeeded. On the real account the 200-day row's "Change
  the numbers" opened the rule test "From Dec 27, 2016 to Dec 24, 2026 ... The
  same days as the published-rules table."; running it gave "$10,000 became
  $639,872 under the rule and $492,826 held", the row's figures exactly. (One
  backtest run on production, as any use of the rule test is.)
- 10:23 **#474 merged → `f585bdf`.** GitHub: API agreement, Postgres and iOS
  package tests passed; the Mac build job cancelled in the queue, no failed
  step.
- 10:24 `f585bdf` built and installed on Jimmy's iPhone.
- 10:24 **Every Slice L PR is merged: #467, #468, #469, #470, #471, #472,
  #473, #474.** No builder has anything in flight. The merge appointment for
  Slice L has no further use and is treated as ended.

## Still to verify (cannot be done by the planner alone)

- The nightly job's first run, 18:45 New York on 2026-12-28: its WARNING line
  is in production logs the planner cannot read. After it, `POST
  /api/unusual-today` signed out should return checked rows for the twenty
  sample names with `session_date` 2026-12-28: that the planner can check.
- Rows 2 to 5 of the classic-rules table on real bars against an independent
  calculation.
- Signed-out screens on a device; a new user with no stocks; live VoiceOver.
- An Ask answer that cites the scan; the `ask_timing` log line.
- The "New filing" mark on real data.

## Found outside Slice L

- Ask's number check is loose for any item that carries many figures: a value
  passes when it is within rounding of any number in a cited item, or of 100
  times it. The existing 30-closes item already has this property. Not
  measured for closes; unassigned.

## Slips

- D17: the plan's "unusual today" rule would have marked most cards every
  day. Not caught on paper or in -demo; caught on the first real-account run.


- Wrote "07:40" for the merge appointment before running `date`; it was 07:28.
  Corrected in the plan the same minute.

- A broker holding that is not a stock (a Treasury bill) shows on Today as a
  card with its identifier and a dash for the price. Not new with L4: the tiles
  and the old rows took every holding unfiltered. Unassigned.

- ETFs a user holds are in neither ticker list, so "unusual today" and the
  classic-rules table both answer "Livermore doesn't check / run the rules on
  this stock" for them. Accepted for Slice L; unassigned.

- On 2026-12-24's close five of fifteen checked stocks on one account were
  marked for the same indicator ("Average daily range"). Correction to what
  the planner first told Jimmy: the reading is a HIGH range, not a quiet week
  (the sample reads "MSFT's daily range averaged 6.9% of its price over 14
  sessions ... at or above this on 0.8% of days"). Not shown to be wrong; if one indicator
  often marks many stocks at once the mark carries little. Not changed.
