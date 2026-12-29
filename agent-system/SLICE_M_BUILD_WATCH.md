# Slice M build watch

Plan: `docs/SLICE_M_PLAN.md`. Planner reviews; builders implement. **Merge
appointment, 2026-12-28 15:54 PST, Jimmy's words:** "yes, merge Slice M
yourself, you have same permission as K and L". Scope: the planner reviews and
merges Slice M PRs only, addresses him as "Mr Gu", stops and waits if usage
runs out. Not covered: #399, #466, production writes by hand, Railway
variables, secrets. Merge rule D1 from Slice L applies (Linux checks green on
GitHub; the two Mac checks may be replaced by the planner's own `swift test`
and build at the exact head when the hosted job has not started in 15 minutes).

## Log

- 2026-12-28 15:28 PST. Plan written from Jimmy's message (three Ask changes),
  M4 added a minute later from "where is my grid chart, I want that back!!".
  Both builders briefed (phone: M4, M2b, M3; backend: M2a, M1).
- 15:29. Signed-out `POST /api/unusual-today` for eight sample names: all
  `checked`, rows dated 2026-12-24 (the nightly job's first run is 18:45 New
  York today and had not run).
- 15:41. **#475 (M4, the grid back), head `cc1575b`: reviewed, passes, not
  merged.** Restored from `7044658`; `swift test` 591 passed; build succeeded;
  on the signed-in simulator against production the grid shows six tiles above
  "Your stocks", the list and its summary line are unchanged. Builder's two
  choices accepted: one "Show all" for grid and list; no separate header.
  Builder's first paint: main median 2,400 ms, grid 2,361 ms. GitHub checks
  were pending when looked at.

- 15:46. **Nightly "unusual today" job, first run: rows arrived.** Signed-out
  `POST /api/unusual-today` for the same eight sample names at 15:46:36 (the
  job is scheduled 18:45 New York): every row `checked` with `session_date`
  2026-12-28; 6 `unusual`, 0 `unusual_new`. This closes Slice L's "nightly
  job's first run" check as far as it can be seen from outside; the job's
  WARNING line in Railway's log is still unread (the planner cannot read it).
- 15:50. **#476 (M2a, rule-test period), head `7ddb1f8`: reviewed, one change
  asked.** Backend 3,955 passed, 1 failed (a timing test in
  `test_unusual_today.py`, passes 3 of 3 alone; machine was building); 222
  routes. Accepted: `no_trade` and `note` as fields, not a new status. Asked:
  the pullback rule has no 200-day average for its first ~14 sessions (the
  engine loads 252 days for custom_build); to be fixed by an opt-in longer
  load window, default unchanged. D-M1: no pass until the Postgres migration
  job has run green at the final head. M1 notes answered: the number check is
  already per cited item (the plan was wrong); unit-aware check agreed; the
  phone is to decode unknown item kinds tolerantly (added to M3).

- 15:50. **#477 (M3 part 1, draft), head `d5cfd90`: looked at on the real
  account, no changes asked.** `swift test` 593 passed; opening state, the
  filing hook and the price hook with the earlier answer folded to one line all
  as the plan describes. Stays a draft until the period choice, the model
  headline and tolerant decoding of unknown item kinds are in. Screenshots sent
  to Jimmy.
- 15:55. **D-M2 (number check, M1): option A.** The builder measured integers
  0 to 100 passing with every item cited: old items 39 plain / 27 % on main,
  22 / 27 with the new unit- and date-aware check; old items plus q1 and t1
  51 / 46 on main, 44 / 46 new. The rule is stricter on the same items; the
  higher count with q1 and t1 is true figures. Accepted with both rows stated
  in the PR plus rows for q1 alone and t1 alone. Tagging every field with its
  unit (so "17%" cannot pass on $17 billion) is recorded as a possible
  follow-up, not built.

- 15:55. **#475 MERGED** at head `cc1575b` → main `f9afc97`. Every GitHub
  check had passed, both Mac jobs included. The iPhone build of `f9afc97`
  succeeded; the install failed because the phone was not reachable, to be
  retried.

- 16:17. **#476 MERGED** at head `d53b4cf` → main `b859b93`. The warm-up fix
  is an opt-in engine parameter (`custom_build_lookback_days`, default 252
  unchanged; the classic-rules table passes 305), so the 23-strategy fixture is
  untouched. Planner's run at `d53b4cf`: backend 3,962 passed; `swift test`
  587 passed; simulator build succeeded. GitHub: API agreement and the Postgres
  migration job passed; iOS package tests cancelled in the queue and the iOS
  build still queued after 15 minutes (D1 applied).
- 16:19. **#476 on production.** Deployed within two minutes. Signed out:
  NVDA with no period returns `not_run`, `period` 18m and six periods; `10y`
  likewise; an unknown period (`2y`) is refused by validation. Signed in (the
  simulator, build of #477's first head, which sends no period): the third
  question's table reads "5 published rules on NVDA, Jun 30, 2025 to Dec 28,
  2026: 3 ended above holding, 2 below." Jun 28, 2025 is a Saturday, so the
  first session is Jun 30: correct. Holding ends below its start over these 18
  months, and the rules split 3 to 2, where the ten-year table had 2 to 3 with
  holding far ahead: the period changes the picture, which is why Jimmy asked.
  The pullback row traded 7 times. Not checked against an independent
  calculation. `/health` read "degraded" (market-pulse warm-up not yet run)
  seconds after the restart.

- 16:39. **#478 (M2b, period choice on the phone) MERGED** at head `c62147a`
  → main `e5a8cb6`. Planner's run at that head: `swift test` 595 passed;
  simulator build succeeded. The local `refresh_openapi.py --local --check`
  fails on this machine for an unrelated reason (the local pydantic names the
  backtest schemas `-Input`/`-Output`); GitHub's API-agreement job passed, as
  did Postgres. iOS package tests cancelled in the queue; the iOS build was in
  progress at the 15-minute mark (D1). On the real account against production:
  the table shows "· 18 MONTHS" with the period row; "1 year" re-asked the
  server and read "5 published rules on NVDA, Dec 29, 2025 to Dec 28, 2026: 5
  ended above holding, 0 below."; "Change the numbers" from that table's first
  row opened on "Period: 1 year", the same days, and its run gave exactly the
  row's figures. A `no_trade` row has not been seen on real data (unit-tested
  only). The period ids are open enums on the phone, so a new server period
  does not break an older build.
- 16:44. **#479 (M1, figures and indicators) MERGED** at head `cda0903` → main
  `1d14074`. Planner's run: backend 3,977 passed at the head; merged with main
  `e5a8cb6` locally, `swift test` 595 passed, build succeeded, and the Ask and
  classic-rules backend tests (145) passed. GitHub: API agreement and Postgres
  passed; both Mac jobs cancelled in the queue (D1). Code read: `figures.py`
  computes everything from the filings route's own values, never compares
  quarters of different lengths, and sends amounts in named units. Deployed by
  16:45. Not yet asked on production: the phone build on the simulator cannot
  decode the new item kinds, so the one question (D11) waits for #477's build.
  Reference for that check, from `/api/company/MSFT/filings` at 16:45: latest
  quarter Q1 FY2027 (Sep 30, 2026, filed Oct 28, 2026); free cash flow $18.63
  billion, down 27.4% from a year earlier; below a year earlier four quarters
  in a row; four-quarter total $59.96 billion against $78.02 billion.

- 16:53. **M1 on production: one question (D11).** On the signed-in simulator
  with #477's build at `aadebdb`: "is MSFT free cash flow declining". Headline:
  "Yes—MSFT free cash flow declined year over year for four consecutive
  quarters." Details: "In Q1 FY2027, free cash flow was $18.63 billion, down
  27.4% from a year earlier." Looked at one source: "MSFT's reported figures, 9
  quarters to Sep 30, 2026", SEC, Oct 28. Every figure equals the reference
  taken from `/api/company/MSFT/filings` at 16:45. The answer shows collapsed
  with "Show the details", "What Livermore looked at (1)" and two prepared
  questions for MSFT. One of the account's daily questions was used.
- 17:05. **#477 (M3, Ask shows the hook first) MERGED** at head `aadebdb` →
  main `6b93922`. Planner's run at that head: `swift test` 604 passed;
  simulator build succeeded. GitHub: API agreement and Postgres passed; both
  Mac jobs still queued after 15 minutes (D1). Seen on the real account:
  opening state, filing hook, price hook, earlier answers folded to one line,
  the model answer's hook, and the rules hook with "See all five", "Try another
  period" and "Change the numbers".
- 17:06. Main `6b93922` built and installed on Jimmy's iPhone. `/health` ok.
- 17:10. First paint of Today on the real account with the final build, seven
  cold launches: 6,277 / 2,335 / 3,748 ms while the iPhone build was still
  running on this machine, then 2,996 / 2,148 / 3,262 / 2,157 ms with it idle
  (median of the four 2,577 ms). In line with main before Slice M
  (2,186 to 3,012 ms).

## Slice M is complete (2026-12-28 17:10 PST)

#475, #476, #478, #479, #477 merged; main `6b93922`. The merge appointment is
treated as ended. Both builders told.

## Not verified

- A "No trade in this period" row on real data (unit tests only).
- The 18-month table's rows against an independent calculation (the rule test
  opened from a row reproduces the row, which checks agreement, not truth).
- An indicator question (`t1`) on production; only the figures question was
  asked.
- The largest accessibility text size, VoiceOver, signed-out and new-user
  screens on a device.
- Both hosted Mac jobs for #476, #478, #479 and #477 (cancelled or queued; the
  planner's own runs stood in, D1).

## Found, not assigned

- The number check still lets many integers pass when an answer cites the
  indicators item (38 of 0 to 100). Tagging each field with its unit would
  tighten it.
- Follow-ups such as "Where is NVDA against its averages?" cost one of the
  daily questions although the server could answer them from its own figures.
- `refresh_openapi.py --local --check` fails on this machine because the local
  pydantic names three schemas differently from CI.

## Slips

- The plan's first commit carried two times written without running `date`;
  corrected in `47a2ccd`.
- L4 removed the grid on the planner's reading of "each stock once". Jimmy did
  not ask for that; M4 restores it.
