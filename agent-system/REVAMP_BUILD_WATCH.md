# Revamp build — review log

Kept by the planning session, which Jimmy made the reviewer of the iOS revamp
build on 2026-12-05. The plan is [`docs/REVAMP_PLAN.md`](../docs/REVAMP_PLAN.md).

**The reviewer's brief, in Jimmy's words:**

> watch IOS:Livermore status and ensure it sticks to the plan we have agreed on
> and build out the version like we have seen on prototype: 1. you can sign
> off PR push as long as it checks out. 2. if spot issue, collect them, no
> need to block. 3. stop the execution if the building derail from our
> existing plan

**Merging, also 2026-12-05.** Asked "Do you want my sign-off to include
merging the PR once it checks out?", Jimmy answered: "Yes, merge too". So the
reviewer merges revamp-build PRs (rows of the plan's section 6) without
per-PR naming, as the standing merger CLAUDE.md allows him to appoint. It does
not cover the reviewer's own docs PR (#399) or anything outside the revamp.

A PR is merged only when: its diff matches its title and its row, with no
unrelated files; CI is green, or a red check is shown to be unrelated; the
row's "Done when" is met with evidence in the PR; and nothing in it leaves the
plan. Squash merge, delete the branch, confirm it is on `main`.

**No more questions for Jimmy, 2026-12-05.** His words: "I will just wait for
you to deliver the project, no more questions for me right?" He also told
IOS: Livermore directly that the reviewer's go-ahead and reviews count as his
for revamp rows. So open questions are settled by the defaults written beside
them in the plan's section 9, and are listed for him at delivery.

## Who is building what

Jimmy, 2026-12-05: "the revamp A1 session still going, you should manage it
with IOS:Livermore, hand off work when needed."

| Rows | Session | State |
|---|---|---|
| A1, A3, A3b, A4, A2b (iOS), A2 (backend) | "Revamp A1" (A1), "IOS: Livermore" (the rest) | **Merged**: #400, #401, #402, #403, #404, #405 |
| B4b (iOS) | "IOS: Livermore" | **Merged**: #410 |
| B1, B2, B3, B4a (backend) | "IOS: Livermore" | **Merged**: #406, #407, #408, #409 |
| C1–C3, D1, D2 | "IOS: Livermore", backend and iOS | Building C1 (the backend for Today), plan approved |

The "Revamp A1" session is idle and does not act on messages. A separate
backend session was proposed twice as a card and withdrawn: the reviewer may
not start sessions from a turn another session began, and one writer for both
sides is simpler.

## Sign-offs

| Date | What | Outcome |
|---|---|---|
| 2026-12-05 | A3 plan from IOS: Livermore | Go-ahead, with five corrections: no dead slider when no broker is linked; no dead-end (new row A3b adds "Trade now"); R20 checked with the bottom bar's height reserved; the entry-at-price-now prefill and the 60-day limit kept as single constants; three additions to the Odds card (entry reached on X of N days, the dates tried, how an entry above the price fills) |
| 2026-12-05 | PR #400, A1 | Reviewed, on plan. Diff read in full for the logic; eight files, all in the Price tab's scope. The two new signals match the hand calculation in the PR (NVDA: -11.5%, -7.6%) and the same numbers were seen in the app on an iPhone 17e simulator against production: both horizons, a signal opened to its arithmetic and chart, and a method sheet. All ten checks passed. **Merged 2026-12-05 as 3cc3c98** |
| 2026-12-05 | PR #401, A3 the trade screen | Reviewed, on plan and on the prototype. Read: the replay changes line by line, the structure of the new arithmetic, the hand-check table (screen = independent replay = old test). Seen on an iPhone 17e (390 × 844) in sample-account mode: the way in, the whole screen with the slider, the Odds clip. R20 holds there with about 12 pt to spare once a 70 pt bottom bar is added. iOS tests (326) and the simulator build passed; the Swift scan was not waited for. **Merged 2026-12-05 as ff0af25.** Two fixes sent to A3b: the odds denominator, and an upper bound on the prefilled give-up distance |
| 2026-12-05 | PR #402, A3b Trade now | Reviewed, on plan. The ticket is text and the clipboard only; no network call. Odds now read 3 of 73 (4%) on NVDA with "167 of 240 ran out" beside it. Seen on an iPhone 17e in sample-account mode: R20 holds with about 30 pt clear with the bar in place. iOS tests (332) and the build passed. **Merged 2026-12-05 as 9571c77.** A4 given the go-ahead with its five changes spelled out |
| 2026-12-05 | PR #403, A4 company-page entry points | Reviewed, on plan. Every changed line read: the five entries removed or repointed, nothing else on the page touched, the screens behind them kept. After-screenshots seen: the page ends at its disclaimer with one "Consider a trade" button; NVDA opens from it at 138.81 / 124.30 / 171.22. The decision card had ended both tabs, not only Price as the plan said; removed from both. iOS tests (332) and the build passed. **Merged 2026-12-05 as 4ba382b.** Slice A's iOS rows are complete |
| 2026-12-05 | A2 plan from IOS: Livermore (account value, backend) | Go-ahead. One new read-only endpoint over the provider's existing account record; no table, no job, no write. Confirmed which accounts count toward the total. Added: a date for the total's freshness, the provider's definition of the value quoted in the PR, no values or account numbers in logs |
| 2026-12-05 | PR #404, A2 account value (backend) | Reviewed, on plan. Every changed line of the service and route read: one provider call (`list_user_accounts`), nothing written, no trading call; a missing value is null, never zero. 19 new tests. The backend suite, the Postgres smoke test, the API-contract check and the iOS tests and build passed. **Merged 2026-12-05 as 2ccb76c.** Production, read a few minutes later: health 200 and `/api/snaptrade/account-value` present in the live API description. Not checkable by any session: a real value, which needs a signed-in user with a linked broker |
| 2026-12-05 | PR #405, A2b account value in the app | Reviewed, on plan. Diff read in full: the value is read once when the broker link loads, a failed read costs only the size, a zero or missing total gives no size, and the note shows beside the size. Seen on an iPhone 17e (390 × 844) in sample-account mode with the builder's partial-total build: 27 shares, −$392 / +$875, "of $40,000 · Dec 4", the note under the slider, about 17 pt still clear above the bottom bar. Hand check: floor(400 ÷ 14.51) = 27. Signed out also seen: no size, "Link a broker". iOS tests (341) and the build passed. **Merged 2026-12-05 as 6fcfff9** |
| 2026-12-05 | B1 plan from IOS: Livermore (stored trades, backend) | Go-ahead. One new table `trade_plans`, created at startup by the existing create-if-missing step; no existing table, column or row touched; no scheduled job. Four changes: an edit endpoint for the prices; the monitor never closes a trade, the user does, with a reason and an optional price; a stored quantity; "Needs you" read from the existing notice inbox, so nothing extra on the table. Cap of 50 open trades per user accepted |
| 2026-12-05 | PR #406, B1 stored trades (backend) | Reviewed, on plan, with the four changes in. Every line of the model, schemas and routes read. Run by the reviewer on its own checkout: the 28 new tests pass, the app imports with 201 routes, and the table compiles for Postgres with no foreign key, no server default and three indexes. backend-ci (the Postgres file and the full suite), the API-contract check and the iOS tests and build passed on the updated head. Jimmy was told what it adds to production before the merge. **Merged 2026-12-05 as dfbfa86.** Production, read after the deploy: health 200, the four `/api/trades` paths in the live API description (180 paths), signed-out GET is a 401. Not checkable by any session: that the table exists in production; the first signed-in save proves it |
| 2026-12-05 | B2 plan from IOS: Livermore (the trade monitor, backend) | Go-ahead. Its own job on New York time, every 5 minutes in regular hours; one setting, `TRADE_MONITOR_ENABLED`, default off, that holds back the price fetch, the write, the notice and the email; entry, give-up and target only (signals wait for B3); the job never changes a trade. Six changes: the notice says when the price was reached; only bars after the save count; an entry at the saved price is defined; a row lock so two runs cannot send two reminders; the price provider's limit stated as a fact and the cap set from it; trade notices kept off every existing screen and count |
| 2026-12-05 | PR #407, B2 the trade monitor (backend) | Reviewed, on plan, with the six changes in. Every line of the job, the email, the inbox and route changes read. Run by the reviewer on its own checkout at f52479e: 53 tests pass across the two files; the switch defaults to off and a run while off returns at once; and a scenario of the reviewer's own (a dip entry saved at 10:02 ET; the 10:00 and 10:05 bars did not count; the 10:35 bar fired one notice and one email, titled with the time; a second run fired nothing; no price fetch while off; the trade unchanged apart from `fired`). Held one check so that Jimmy was told first what it writes and sends once switched on (told at 21:20 PST; no objection). backend-ci, the API-contract check and the iOS tests and build passed on the reviewed head. **Merged 2026-12-05 as 435f0b3.** Production, read within a minute: health 200, ten at once all 200; the new response fields are in the live API description; `/api/trades`, `/api/me/notifications/pending` and `/api/me/notices` answer 401 signed out. The switch is off, so the job does nothing. Not checkable by any session: the job with the switch on, which is Jimmy's to turn |
| 2026-12-05 | B3 plan from IOS: Livermore (signals on the server and the "signals against" reminder, backend) | Go-ahead. The device's arithmetic is ported line for line and held equal by one shared fixture that both the Swift and the Python tests read; the reminder fires once per turn against and re-arms only on a completed daily close; no new endpoint, no schema change, the same off switch. Five changes: the baseline is what the user saw when saving, not the last close; today's bar is appended only when it is today's and not already stored; completed closes are computed at most once per symbol per day so the job stays light in the web process, with one run's time stated; the daily price top-up it triggers is listed among its production writes; the production comparison for five symbols is shown as a table |
| 2026-12-05 | PR #408, B3 signals on the server and the "signals against" reminder | Reviewed, on plan, with the five changes in. Every line of the port, the reminder logic, the job changes and the app change read; the app gains one stored number per signal and nothing shown changes. Run by the reviewer on its own checkout at de46d26: 77 tests pass across the four backend files, and NVDA's nine signals recomputed from the shared fixture with the reviewer's own code equal the app's expected values to 1e-15. backend-ci, the API-contract check and the iOS tests and build passed. **Merged 2026-12-05 as 8143da6.** Production: Railway's deployment status for that commit is success; health 200, ten at once all 200; the trade and notice routes answer 401 signed out. The switch is off. Not checkable by any session: the reminder with the switch on |
| 2026-12-05 | B4 plan from IOS: Livermore ("I placed it", Watch, Plans; one small backend route, then iOS) | Go-ahead, as two PRs. Plans goes at the top of the existing Actions tab until C3, so there is no sixth tab and nothing is removed. A new read-only route tells the app whether reminders are being sent, so the app never promises them while the switch is off. Seven changes: a user with no trades sees the Actions tab almost as today; the new route cannot be mistaken for a trade id, and its hours come from the monitor's own constants; the not-sending wording promises nothing; no double saves; the tab's badge is right without opening it; a reminder stays under "Needs you" until the user opens the trade; dark mode and a larger text size are shown |
| 2026-12-05 | PR #409, B4a whether reminders are being sent (backend) | Reviewed, on plan. Diff read in full: one signed-in, read-only route, `GET /api/trades/reminders`, declared before the trade-id routes and tested both ways; its hours and delay come from the monitor's own constants, which the reminder email now reads too. It reads one setting and writes nothing. backend-ci, the API-contract check and the iOS tests and build passed. **Merged 2026-12-05 as 00b14e7.** Production: the route is in the live API description (181 paths) and answers 401 signed out; health 200 |
| 2026-12-05 | PR #410, B4b Watch, "I placed it" and Plans (iOS) | Reviewed, on plan. **Not merged: two fixes asked for.** Read: the changes to the session, sizing, Actions tab, tab bar and trade screens, the whole trade store, the Plans section, rows and the form. Seen by the reviewer on an iPhone 17e (390 × 844) in sample-account mode: R20 holds with both buttons before a save (about 30 pt clear); the tab's badge is right at launch and drops on opening a trade; the "I placed it" form is prefilled; a trade's page shows its plan and the reminder as sent; empty Plans is one line. Fix 1: after Watch, the saved note is three lines and pushes the Duration and Wind cards under the bar and the history bar off the screen, so R20 fails after a save. Fix 2: Watch followed by "I placed it" on the same prices makes two trades, and a trade identical to one saved in an earlier session is saved again |
| 2026-12-05 | PR #410, B4b after the two fixes | Fix commit bdaf080 read in full. Seen again by the reviewer on an iPhone 17e (390 × 844) with the builder's build of that commit: after Watch, "Saved to Plans." sits over the bar and goes by itself, the button reads "Watching ✓", and the page keeps its height with Duration, Wind and the history bar whole (R20 holds after a save); Watch followed by "I placed it" on the same prices left one trade, in a trade, and no second one. iOS tests (357), the simulator build, the backend checks and the Swift scan all passed on bdaf080. **Merged 2026-12-05 as 3641e30.** Slice B is complete. Not checked by anyone: a signed-in save against production, which is also what proves the `trade_plans` table exists there |
| 2026-12-05 | C1 plan from IOS: Livermore (the backend for Today) | Go-ahead. Four public, read-only routes under `/api/today`: today's move against a normal day for a list of symbols, the eleven sector rows with five weekly Chaikin Money Flow values, a sector's stocks ordered by how unusual today is, and the largest companies for a new user. No table, no job, no write; stored bars and the existing quote cache only, so no new kind of provider call. Decided: one money-flow value per week, not overlapping; the approved heading "Where money moved" stays, the method card says honestly what the measure is and no dollar figure is shown; the app's "typical day" moves to completed sessions in C2. Five changes: say which session a move belongs to (a weekend read is Friday's); report the largest-companies list from production before C2 depends on it; the same rate limiting and symbol checks as the existing public routes; the sector rows computed once per day; a stale range is flagged wherever it ranks a stock |

## Issues collected (not blocking)

| # | Row | Issue | Raised |
|---|---|---|---|
| 1 | A1 | The "Method and source" button on the Key levels card is 36 × 28 points; the app's other controls and the prototype use 44. Small touch target | 2026-12-05, from the work in progress |
| 2 | A1 | On a signal card, when the value is at the end of its scale the marker sits off the left end of the track, and the track starts at a different place on each card because the value's width varies | 2026-12-05, seen in the simulator |
| 3 | A1 | Not seen by anyone: dark mode, VoiceOver, a stock with under 200 days of history (tests only), and a live market session. The PR says so | 2026-12-05 |
| 4 | Backend | Found by the A1 builder: `/api/data/daily/{symbol}` returns different `adjusted_close` values for the same days depending on the `start` asked for. The app always asks for six years, so it agrees with itself. Outside the revamp; belongs with the price-basis work | 2026-12-05 |
| 5 | A3 | Fixed in A3b: the odds headline divided by every finished try, so many timeouts made a trade look worse than its break-even comparison supports | 2026-12-05, seen on NVDA |
| 6 | A3 | Fixed in A3b: the prefill could open with a give-up price 18.5% from the entry when key levels were far away | 2026-12-05, seen on NVDA |
| 7 | A3 | On a 390 × 844 phone the payoff line wraps to three lines and leaves about 12 pt above the future bottom bar. It fits, with no room to add height | 2026-12-05 |
| 8 | A3 | Not seen by anyone: Put on the sample chain, signed out, dark mode, VoiceOver, larger text sizes | 2026-12-05 |
| 9 | Process | Merges no longer wait for the Swift code scan (about 25 minutes, not required by main). Its result is read afterwards. Read at 21:15 PST: the scans on main passed for the merges of #403, #404 and #405; the one for #406 was still running | 2026-12-05 |
| 10 | Review | Issue 6's diagnosis was the reviewer's mistake, found by the builder: the 18.5% give-up price on NVDA came from the old entry and exit card's default (twice a typical day, which for NVDA is 9.4% of the price), not from the trade screen's prefill, which gives 10.5%. The band added in A3b is a harmless guard. A4 corrects the code comment that repeated the mistake | 2026-12-05 |
| 11 | A3 | Correction to issue 8: Put on the sample chain was seen by the builder in A3 | 2026-12-05 |
| 12 | A2b | A total in a currency other than the stock's is sized as if it were the same money. Until there is a conversion it should give no size and say why. Sent to B4 | 2026-12-05, from the diff |
| 13 | A2b | Before the broker link has loaded, the trade screen reads "Link a broker" even for a linked user, and it is not confirmed that an open screen updates when the value arrives. Sent to B4 | 2026-12-05, from the diff |
| 14 | A2b | Not seen by anyone: a real linked account, a non-USD account | 2026-12-05 |
| 15 | A3 | Correction to issue 8: signed out was seen by the reviewer during the A2b check | 2026-12-05 |
| 16 | B1 | The trade routes return times with no time zone marker (UTC by convention, as option plans do). The app must read them as UTC. Sent to B4 | 2026-12-05, from the diff |
| 17 | B1 | A watched trade that was never entered can be closed with the reason "target" or "give-up". Harmless; the app should offer only "other" there | 2026-12-05, from the diff |
| 18 | B2 | A symbol whose price fetch keeps failing always sorts first for the next run, so enough of them could use up the per-run cap and starve the rest. Sent to B3 | 2026-12-05, from the diff |
| 19 | B2 | The reminder's time is the 5-minute bar's label, so "at 10:35" can be up to five minutes off | 2026-12-05, from the diff |
| 20 | B2 | The price provider's per-minute limit for this account is not on record; the per-run cap is 60 symbols for that reason. The number of production replicas is not on record either; a row lock covers two overlapping | 2026-12-05, from the PR |
| 21 | B2 | Emails carry a placeholder postal address unless `CAN_SPAM_ADDRESS` is set on Railway. Existing emails have the same placeholder; outside the revamp | 2026-12-05, from the diff |
| 22 | B3 | No holiday calendar exists in the code, so a stock's daily closes count as current when they reach SPY's last close, and SPY's when within four days of the expected session. A stated assumption | 2026-12-05, from the PR |
| 23 | B3 | The production comparison used the public daily-prices endpoint for both sides, because the builder has no production database access. It shows the two computations agree on the same prices, not that the job reads the same rows; the job's query is the endpoint's own | 2026-12-05, from the PR |
| 24 | B2, B3 | With the switch on, the monitor also triggers the daily price top-up (Alpha Vantage, about one call per watched stock per day), writing `price_bars` | 2026-12-05, from the PR |
| 25 | B4b | Screens not driven by the reviewer, seen only in the builder's screenshots: the not-sending and could-not-check wordings, a refusal, moving a price, closing, deleting, dark mode and larger text | 2026-12-05 |
| 26 | B4b | In sample-account mode the reminder line says reminders are being sent. That is the sample's own answer, not production's, where the switch is off | 2026-12-05, seen in the simulator |

## Stops

None.
