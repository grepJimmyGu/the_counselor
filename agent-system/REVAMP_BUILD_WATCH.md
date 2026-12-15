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
| B4b, C2, C3, D2 (iOS) | "IOS: Livermore" | **Merged**: #410, #413, #414, #416 |
| B1, B2, B3, B4a, C1, C1b, D1 (backend) | "IOS: Livermore" | **Merged**: #406, #407, #408, #409, #411, #412, #415 |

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
| 2026-12-05 | PR #411, C1 the backend for Today | Reviewed, on plan, with the five changes in. Both new source files read in full. Run by the reviewer on its own checkout at e5a073b: 16 tests pass, the app imports with 206 routes. backend-ci, the API-contract check and the iOS tests and build passed. **Merged 2026-12-05 as 165334b.** Verified against production by the reviewer, read-only: for NVDA, AAPL and JPM the reviewer's own recomputation from the public daily prices equals the route exactly (range 12.9871 / 7.3392 / 7.8684; ratio −0.835 / −0.133 / −0.385); XLK's five weekly money-flow values and its 5-day return equal the reviewer's; a Saturday-night read says the session is 2026-12-04 and the market is closed; 30 symbols take 1.02 s cold and 0.23 s warm; bad symbols are refused. The largest-companies list has two flaws, sent to a small follow-up (C1b) |
| 2026-12-05 | PR #412, C1b Today's lists | Reviewed, on plan. Diff read in full: one share class per company, the label "Livermore's large-company list" in place of "S&P 500", the count of companies in no sector returned, and six still-traded companies given a sector. The list is not shrunk. backend-ci, the API-contract check and the iOS tests and build passed. **Merged 2026-12-05 as 9d7a1c0.** Production: the largest list is AAPL, GOOG, NVDA, MSFT, AMZN, TSM, TSLA, AVGO, META, LLY, BRK.B, WMT, from 522 companies with 11 lacking a market value; the technology sector has 70, and 33 are in no sector |
| 2026-12-05 | C2 plan from IOS: Livermore (the Today screen, iOS) | Go-ahead. Today's blocks go on the Research tab above what is there now, which stays unchanged below until C3. A new user is one whose watchlist is still the untouched starter list with no holdings; they see the largest companies, labelled and dated. Decided: no Ask bar in C2 (D2 adds it with the chat it opens). Six changes: the screenshot reader takes a ticker only from a line that also has a price and never from the status bar; a list longer than 50 is read in chunks, up to 100; a shorter, dated heading for the largest companies that leads to search; an empty "Prices you care about" is one line, not hidden; refresh no faster than the tab's existing cadence; the method card credits Wilder for true range only |
| 2026-12-06 | PR #413, C2 the Today screen (iOS) | Reviewed, on plan. **Not merged: two fixes asked for, both on the screenshot import.** Seen by the reviewer on an iPhone 17e (390 × 844) against production: a new, signed-out user sees the largest companies, dated and labelled as not theirs; the tile block stays about 199 pt at 3, 6 and 12 stocks; a tile opens its company; the eleven sector rows show the values the reviewer computed itself, and a row opens to its stocks with "20 of 70"; an empty "Prices you care about" is one line; Markets and Watchlist are unchanged below. Fix 1: a new user cannot reach the screenshot import. Fix 2: the import has not read a picture for anyone; the reviewer's attempt failed because the picker shows only real screenshots. A debug launch argument is to feed a picture through the same path, with the confirm list shown in the PR |
| 2026-12-06 | PR #413, C2 after the two fixes | Fix commits read in full. Seen by the reviewer on an iPhone 17e with the builder's build of 0d591b9: fed the reviewer's own Stocks-like picture, the import read it on the device and listed AAPL, MSFT, NVDA (already on the list), A, BRK.B and JPM with names and live prices, ZZZZQ as not found, and never AM from "9:41 AM"; "Add 3" added them and the tile block showed the user's own ten. A new user now sees the import row. iOS tests (367), the simulator build and the backend checks passed. **Merged 2026-12-06 as acf76ef.** Not verified by anyone: the photo picker itself, which shows only real screenshots; it needs a real phone |
| 2026-12-06 | C3 plan from IOS: Livermore (two tabs and the Account button, iOS) | Go-ahead; it is the row as planned. Two tabs, Today and Plans, and an Account button on both. Unreachable after it: the Strategies, Agent and Actions tabs, the template gallery, both order tickets. The screens are unlinked, not deleted, so it can be reversed. The backend is left alone. Decided by the plan's defaults: exits waiting on a decision leave the app (the website keeps them; the builder is to confirm where); saved option plans leave the app; nobody's agent is turned off for them, but while a user's agent is on, Account keeps one row to turn it off. Also asked: the broker screen keeps linking and holdings and drops order-only controls; launch stops loading what only the removed tabs needed; no remaining screen names a removed tab; the PR lists each thing a user can no longer do and where it can still be done |
| 2026-12-06 | PR #414, C3 two tabs and the Account button | Reviewed, on plan. Source diff read in full: the tab bar is Today and Plans; Account opens as a sheet from a button on both; the broker screen loses its order-only row and wording; launch reads the trades, the reminder status and whether the agent is on, and no longer the notice inbox, exits or agent findings. The leftover "Test a strategy" link sits in a card nothing constructs. Seen by the reviewer on an iPhone 17e in sample-account mode: both tabs, the Plans badge, the Account button and sheet with "Portfolio agent is on". iOS tests (372), the simulator build and the backend checks passed. **Merged 2026-12-06 as dd087fb.** Slice C is complete. The PR lists what a current user can no longer do in the app and where each is still possible |
| 2026-12-06 | D1 plan from IOS: Livermore (the chat grounded in news and market data, backend) | Go-ahead. A new `POST /api/ask`: signed in, one question, no history, no tools. Retrieval is done in code and each item gets an id; the model must cite ids, and code rejects an answer that cites an unknown id, states a number not in the cited items, links anywhere, or recommends. Nothing about the user is sent to the model. No new table. **It can cost money per use**, so it ships off (`ASK_ENABLED`), with 20 questions per user per day and a global ceiling of 2,000 a day. The builder's estimate from published prices: about $0.0004 an answer on gpt-4o-mini (at most $1.60 on the worst day) or about $0.005 on gpt-5 (at most $20). Which model production runs is not known to any session. Decided: the model defaults to the one production already uses; an Ask question must not use up a website-chat turn; the global ceiling is a setting. Five changes: a status route so the app knows whether Ask is on and where a question is sent; the number check tested on the pass side too; a provider failure does not count against the user; the production writes listed; every reader of the chat tables checked |
| 2026-12-06 | PR #415, D1 Ask on the backend | Reviewed, on plan, with the four decisions and five changes in. The route, the prompt, the checks, the quota filter and the gateway addition read line by line. Run by the reviewer on its own checkout at 81f1652: 57 tests pass; the defaults are off, no model name, 20 and 2,000, 600 tokens, 30 s; and ten answers of the reviewer's own went through the checks as intended (a true answer with a date and a rounded percentage passes; a remembered number, a number from an uncited item, advice, a prediction, a link and an unknown id are each rejected). backend-ci and the API-contract check passed. Jimmy was told the cost before the merge. **Merged 2026-12-06 as 0c97ded.** Production: the two routes are in the live API description (187 paths) and answer 401 signed out; health 200, ten at once all 200; market pulse still returns its LLM-written narrative. Ask is off, so it calls no model. Not checkable by any session: a real answer |
| 2026-12-06 | D2 plan from IOS: Livermore (the Ask screen, iOS), the last row | Go-ahead. The Ask bar is Today's first row and reads the status route, so it says the truth before anything is typed: signed out, switched off, no model, questions left, or the time the cap resets. The screen shows the question, one paragraph, a picture drawn from the answer's data, and "What this used" with source and date; an answer opens its company. Every status has its own plain state; a withheld answer never shows its paragraph. The line saying where a question is sent is built from the server's own provider host. No history view. Decided: Ask is not added to the company page. Three small changes: the sample account answers a "buy" question descriptively, as the real route would, instead of rejecting it; the bar's count updates from every reply; the field stops at 500 characters |
| 2026-12-06 | PR #416, D2 the Ask screen | Reviewed, on plan, with the three changes in. The store, the bar's wiring and the copy read. Seen by the reviewer on an iPhone 17e (390 × 844) in sample-account mode: the Ask bar reading "17 left today" above a tile block still 199 pt high; the Ask screen with the line saying where a question is sent and three starting questions; an answer with its paragraph, the closes drawn as a chart, "What this used" with each source and date and the drawn item marked; "Open NVDA" opening the company page. iOS tests (386), the simulator build and the backend checks passed. **Merged 2026-12-06 as e459f21.** All fifteen rows of the plan are on main. Not checkable by any session: a real answer |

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
| 27 | C1 | The largest-companies list shows Alphabet twice (GOOG and GOOGL), and the list it is drawn from holds companies that are not S&P 500 members (TSM, ASML, SNAP and others) while the response calls it "S&P 500". Sent to C1b | 2026-12-05, from production |
| 28 | C1 | 39 of the 525 listed companies are in no sector under the static map, so they are missing from every sector's list. Most no longer trade; BK, CMA, CTRA, FI, K, MMC and STX are live. Sent to C1b | 2026-12-05, from the code |
| 29 | C1 | Stored market values were read on different days, from 2026-10-02 to 2026-12-06, and 11 companies have none. The order of the largest list is therefore approximate; the Today screen must show the dates | 2026-12-05, from production |
| 30 | C1 | The existing public routes have no per-client rate limit, and the four new ones follow them: the shared 30-second quote cache and per-request caps are the only bound on provider calls. Outside the revamp | 2026-12-05, from the PR |
| 31 | Review | Issue 28's "live" companies were the reviewer's assumption, corrected by the builder against each ticker's last trade date: BK, CMA, CTRA, FI, K and MMC last traded months ago (renamed or acquired; not confirmed which). Of the 39 with no sector, six still trade and now have one; 33 stay counted as unassigned | 2026-12-05 |
| 32 | Backend | The large-company list (`SP500_TICKERS`) holds 33 tickers that no longer trade or now belong to another company. Refreshing it is a separate decision under the repo's "expand only" rule. Outside the revamp | 2026-12-05, from the PR |
| 33 | Backend | In production, 264 of the 410 stocks read across the eleven sector lists have a normal-day range two sessions old (through 2026-12-02); 146 are current. Stored daily prices are topped up when a company page is opened, and the daily job covers only part of the list. Stale ones are flagged and ranked after current ones, as designed, so "changing most" draws mostly on about a third of each sector. Extending the daily job to the whole list would write to production on a schedule and add provider calls: Jimmy's decision | 2026-12-06, from production |
| 34 | C2 | Not seen by the reviewer, only in the builder's screenshots: 30 stocks, dark mode, a larger text size, the method cards. Not seen by anyone: a live market session, a signed-in user with broker holdings, the photo picker on a real phone | 2026-12-06 |
| 35 | C2 | An existing user who never edited the starter watchlist is treated as a new user and sees the largest companies in the tile block until they add or remove a stock. Their watchlist below is unchanged | 2026-12-06, from the code |
| 36 | C2 | Right after adding stocks from a screenshot, their tiles are grey with no move until the next refresh. Sent to C3 | 2026-12-06, seen in the simulator |
| 37 | C2 | A user whose watchlist is still the starter list and who imports from a screenshot ends with the starters plus the imported stocks as "Your stocks", though they never chose the starters | 2026-12-06, seen in the simulator |
| 38 | C2 | On the Mac, Apple's text recognition returns nothing for a one-letter ticker ("A"); on the iPhone simulator it reads it. A row with a price and no readable ticker is now listed as not read and named by its company line, never guessed | 2026-12-06, from the builder |
| 39 | C3 | No longer possible anywhere, in the app or on the website: the Agent tab's findings, chat, settings and "Check now" (only turning the agent off remains, in Account); the notice inbox and mutes; saved option plans and the option builder; both order tickets; the broker screen's order controls | 2026-12-06, from the PR |
| 40 | C3 | Still running on the backend with no screen in the app: exit emails for strategies saved from templates (they link to the website, where an exit can still be answered), and the agent's scheduled checks and emails for any user who leaves it on | 2026-12-06, plan Q5 and Q6 |
| 41 | C3 | The Create-account footer says an account "reminds you about" watched trades, which the backend does not do while the monitor is off. Sent to D2 | 2026-12-06, from the diff |
| 42 | C3 | Not seen by the reviewer, only in the builder's screenshots: signed out, turning the agent off, dark mode and the larger text size | 2026-12-06 |
| 43 | D1 | Which model production runs (`LLM_MODEL`) is not known to any session; the cost of an answer depends on it. Jimmy can read it on Railway | 2026-12-06, from the PR |
| 44 | D1 | A model that works out its own figure from the prices ("down 6% over the week") is rejected, because that number is in no item. How often a real model does this is unknown until Ask is on; the `ask_check` log lines will show it | 2026-12-06, from the reviewer's own cases |
| 45 | D1 | Questions and answers are kept in the chat tables with no clean-up, as chat rows are today | 2026-12-06, from the PR |
| 46 | Backend | After each deploy the first read of market pulse is slow (15.6 s on 2026-12-06, then 0.27 s). A known cold start; tonight's merges each caused one | 2026-12-06, seen in production |
| 47 | D2 | The line on the Ask screen says where the question is sent and that nothing is kept on the phone. It does not say that Livermore's server keeps the question and the answer | 2026-12-06, from the diff |
| 48 | D2 | In the sample account the NVDA answer says "2.3 times a normal day" while Today's sample tile says 0.8×. Sample data only | 2026-12-06, seen in the simulator |
| 49 | D2 | Seen only in the builder's screenshots: the market and sector answers, every status other than answered, the bar's other states, dark mode and the larger text size | 2026-12-06 |

## Delivery, 2026-12-06

All fifteen rows of the plan's section 6 are merged: #400 to #416, less #399
(the plan itself, which waits for Jimmy to name it). No stop was called.

**Defaults used in place of questions** (Jimmy asked not to be asked):

- The trade screen opens with the entry at the price now; the odds look 60
  trading days ahead.
- Two of the three weighted signals leaning against a trade is the reminder
  line; which three are weighted for short-term and long-term is the plan's.
- A new user is one whose watchlist is still the untouched starter list; they
  see the largest companies.
- Ticker search sits at the top of Today.
- Until C3, Plans sat on the Actions tab and Today on the Research tab.
- No Ask bar until the chat existed; Ask is not on the company page.
- One cap for everyone on Ask (20 a day) and on open trades (50); tiers are
  undecided.
- Money flow is one Chaikin value per week from the sector funds, under the
  heading "Where money moved", with no dollar figure.
- The backend was left alone for strategies saved from templates (their exit
  emails) and for the agent's scheduled checks.
- Exits waiting on a decision and saved option plans left the app; while a
  user's agent is on, Account keeps one row to turn it off.
- An Ask question does not use up a website-chat turn.

**Only Jimmy can do or decide:**

- Name PR #399 to merge the plan and these records.
- Turn on reminders: `TRADE_MONITOR_ENABLED=true` on Railway, then redeploy.
- Turn on Ask: `ASK_ENABLED=true`; first read `LLM_MODEL`, which sets the
  cost, and set `ASK_MODEL` if a cheaper one is wanted.
- Try it signed in on his phone: the first saved trade proves the
  `trade_plans` table exists in production; the first linked-account read,
  the first reminder, the first real answer and the photo picker can only be
  seen there.
- Whether to delete the unlinked screens once he has lived with two tabs.
- Whether to run a daily price refresh over the whole large-company list
  (issue 33), clean the 33 dead tickers out of it (issue 32), and rate-limit
  the public routes (issue 30).
- The website, which was to follow only after he has seen this.

## Slice E (Today, second pass), from 2026-12-06

Jimmy approved Slice E on 2026-12-06, then handed the planning session the
merges ("you can merge the Slice E PRs") and the backfill ("you take over
backfill and merge as well, as long as you can confirm data quality and
calculation accuracy"), and added loading speed as a rule (R36 to R38).

### E1, PR #417 at 43b74cd: sent back, not merged

Ran: the 29 new tests and 48 related existing tests pass on my checkout
(Python 3.9); the app imports (210 routes); no 3.10-only syntax. Production:
live quotes carry the trade time for index symbols; responses are compressed.

**Held for one defect (R28, R30).** A stored series that has gone stale is
measured and drawn as if current. With EEM's shape in production (stored
through 2026-05-01, live quote from 12-04) the function returned 1M as
"covered", first value the May 1 close, two points, +10.61%. Asked for: a
range is covered only when its first value is within 5 sessions of the range's
start and the stored series is at most 3 sessions behind the latest session;
the same in the week fallback and in the catalogue's list of offered ranges;
tests for each.

Also asked, same push: bound the quote lookup so a slow provider cannot stall a
chart; cache the catalogue's date spans; the backfill script's dry-run quality
report.

To check after deploy: whether a fund's quote after the close equals its
stored close (if not, the panel and the card differ by cents).

### E1, PR #417 at 0f42298: merged as ccc05ea (2026-12-06)

The builder fixed the stale-series defect (a range is refused when its first
value is more than 5 sessions from its start or the stored series is more than
3 sessions behind), bounded the quote lookup at one second, cached the
catalogue's spans, rebuilt the backfill script with a quality report, and kept
provider keys out of its output.

Re-check: 92 tests pass on my checkout; my own scenarios
(`scratchpad/chk/e1_check.py`: the EEM shape refused for every daily range,
lags of 1, 3 and 4 sessions, splits both ways, an unrecorded split, YTD, a
range starting on a weekend, short history) all pass; both CI test checks
green.

After deploy, against production:

- Catalogue: 33 entries (5 index levels, 28 funds), four on by default.
- 47 series pulled: every `change_pct` recomputes from first and last; dates
  strictly increasing; `last` equals the live quote in every case, including a
  quote from the same session as the last stored close.
- Outside source (Yahoo Finance chart data, daily closes with splits), date by
  date through the route: sp500, gld, soxx, qqq agree over ten years with at
  most one date over 0.1% each; SOXX agrees through both 3-for-1 splits.
- Speed: warm 0.16 to 0.33 s; 10Y is 15 to 16.5 KB as sent. Two misses against
  R38, sent to the builder: gld 1D took 2.31 s on its first call after the
  deploy, and gld 10Y took 0.61 s with ten requests at once.

### The backfill, run by the planning session on 2026-12-06

Jimmy handed it over on condition of data quality. What was done:

1. Dry run with the database forced read-only
   (`PGOPTIONS='-c default_transaction_read_only=on'`): 14 symbols, 54,632
   rows, every check passed. Disk 15.6 of 100 GB.
2. Providers' rows compared with the outside source before writing
   (`scratchpad/chk/outside_check.py`). `^DJI`, `^IXIC`: all 2,765 dates agree.
   `^GSPC`: one date 0.12% apart (2021-08-11). Funds: every date on both
   sides, splits identical, at most one date over 0.1% in the last ten years
   (2017-03-20). Before 2015 the funds differ on a few dozen dates by up to 4%;
   no range the app offers reaches that far.
3. Written, `^DJI` first and verified, then the rest: `^DJI` 2,765, `^GSPC`
   +1,626 (stored rows agreed on all 1,139 overlapping dates), `^IXIC` 2,765,
   SOXQ 1,378, KBE 5,296, KRE 5,146, XBI 5,241, XOP 5,146, IGV 6,387, EFA
   6,362, MDY 6,815, EEM +151. 49,078 rows.
4. A second dry run: 0 rows to insert for all twelve.
5. Read back through the series route, all twelve: changes equal those from
   the outside source's closes, no missing dates.

**Held: `^RUT` and `^VIX`.** The provider returns a Saturday row for `^RUT`
(2025-04-26) and 23 market-holiday rows for `^VIX`; the script would write
them. Asked for the script to drop and list such rows (in E1b). Known
differences that will remain: `^RUT` 2024-07-01 and 07-02 carry the next day's
close (0.19% and 0.14% off); `^VIX` 2026-02-06 is 17.76 against the outside
source's 20.37, with six more dates under 0.9% apart.

The script's usage note names the internal database address, which cannot be
reached from a Mac; the Postgres service's public address was used.

### E1b, PR #418 at c4c2d2a: merged as 48663d5 (2026-12-06)

Jimmy was told before the merge (it extends the 17:40 New York daily job: 11
more funds, and the Dow, Nasdaq Composite, Russell 2000 and VIX levels,
insert-only, sessions only). 100 tests pass on my checkout. It also fixed the
two R38 misses and made the backfill script drop weekend and non-session rows.

After deploy: first calls 0.32 to 0.58 s (gld 1D had been 2.31 s); gld 10Y with
ten at once 0.22 to 0.23 s (had been 0.61 s).

**`^RUT` and `^VIX` loaded** from merged main: dry run read-only, written
(2,765 rows each; `^RUT`'s Saturday row and `^VIX`'s 23 holiday rows skipped),
second dry run 0 to insert. Read back through the route against the outside
source: `^RUT` differs on 2024-07-01 and 07-02 (0.19%, 0.14%); `^VIX` on
2026-02-06 (12.8%) and six dates under 0.9%. Recorded as known differences.
The backfill is complete: 14 symbols, 54,608 rows; 31 of 33 catalogue entries
offer every range (SOXQ and XLC are younger than ten years).

### E2, PR #419 at 692a391: sent back, not merged

31 tests pass on my checkout. Stored path, split arithmetic, 1D and ordering
are right. Two defects on the live path, both reproduced with the PR's own
function:

1. A split not yet stored puts a false move in Bottom 3 (a 2-for-1 split with
   a start close of 100 and a quote of 51 ranks first at −49.0%). Asked for a
   guard: a member whose quote is more than 40% from its last stored close,
   when that close is from before the quotes' session, is left out and
   counted.
2. One quote dated a session ahead of the others leaves "1 of 7 ranked" and
   the refusal fires. Asked for the newest session to be the latest one at
   least half the quotes share.

Also needs a rebase onto main after #418.

### E2, PR #420 (the rebase of #419) at 1939d60: merged as 632d47f (2026-12-06)

Both live-path defects fixed; my reproductions pass against the fixed code;
90 tests pass on my checkout.

After deploy:

- Speed: first calls 0.44 s (1D), 0.98 s (1M ending now), 0.25 s (a past
  selection); warm 0.18 to 0.25 s; ten at once 0.30 to 0.35 s warm and 0.64 to
  0.72 s on a range not asked for before.
- Accuracy: every member ranked independently from Yahoo Finance's daily
  closes (`scratchpad/chk/movers_outside.py`) for three windows. 1D (Dec 3 to
  Dec 4): top 3 identical, WHR identical, ORCL −9.53% against −9.44% (quote
  97.43, outside close 97.52). 1M ending now (from Nov 4) and a past selection
  (Oct 1 to Nov 13): all six identical to two decimals. Counts ranked agree
  (484 and 483).

**What real data showed: the member list puts junk at the bottom.** 1D Bottom
1 is SBNY at −60.00% (Signature Bank, failed in 2023, trading for cents). 1M
and the past selection have PARA at −90.72% and −98.20%: the ticker now
belongs to a different, tiny company. 38 members have no current price; the
outside source cannot price 34. The arithmetic is right; the list is stale
(issue 32, Jimmy's decision). Asked the builder for a guard as E2b: a member
is ranked only if its live quote shows a market value of at least $1 billion,
otherwise left out and counted.

### E2b, PR #421 at df277b5: merged as fb7c93c (2026-12-06)

A member is ranked only if its live quote shows a market value of at least $1
billion. 89 tests pass on my checkout. From the live quotes of all 522
members, six fall under it: PARA, SBNY, AIV, PINE, FMC, BMBL; none has a
missing or zero value. When the live path answered: 478 ranked, 38 with no
current price, 6 not large.

**Found after deploy: the live path does not hold from a cold quote cache
(R38, and R31 in practice).** Member quotes do not arrive inside the 2-second
bound, so the route answers with the stored fallback (ranked through Dec 2,
unscreened, 2.2 s a call) until a fetch completes about 30 s later, and again
once the 30-second quote cache expires. Cause, from `fmp_client.py`: 522
members is six batch calls run strictly one at a time, about 3 s at best; a
failed batch falls to one call per symbol. The 0.44 s I measured after #420
was luck: the Market Pulse warmup had just fetched the same universe.

**My testing pushed the provider into its rate limit.** `/api/live/quotes`
for 60 symbols took 38 s at one point, and the container that started at
19:37 UTC logged `^GSPC warmup failed ... FMPRateLimitError`. No data was
lost (the index series are current through Dec 4) and quotes were back to
0.2 to 0.9 s within minutes. Nothing in the app calls the movers route yet.
Asked the builder for E2c before E3: answer from the last set of member
quotes and refresh behind, one fetch at a time, at most once a minute in a
session and rarely when the market is closed; reuse the Market Pulse warmup's
quotes if they carry what is needed; screen the fallback too.

Lesson for my own checks: probing a route that fans out to the provider is
itself provider load. Count the calls a route can cause before timing it in a
loop.

### E3, PR #422 at 1c23859: reviewed, waiting for a rebase (2026-12-06)

399 app tests pass on my checkout. Driven on my iPhone 17e simulator, sample
account and signed out: Market today is first; the four index cards equal
production's quotes and changes (7,297.07 ▼1.47%, 24,186.78 ▼2.37%, 50,760.79
▼0.77%, 2,772.90 ▼0.21%); points carry no currency sign and a fund card shows
dollars; the Edit list labels each entry "Index level" or "Fund price · tracks
..."; rows with a level sort nearest first; a watched price added for COST at
900 reads "$205.04 below the price (18.6%)" and survives signing out; the Add
sheet says "Nothing reminds you". The builder's request logs confirm launch
goes from six requests (two of them doubled) to three, signed out.

To do before merge: rebase onto main (it conflicts; `openapi.json` needs
refreshing) and keep every card's name on one line, so the row stays one
height. Collected, not blocking: the sample account still asks for the
largest companies although it has holdings; SPAXX, a cash fund, is treated as
a stock; the keyboard stays on the search field after a stock is chosen;
"-0.0%" in Where money moved.

### E2c, PR #423 at af3e893: merged as db989b7 (2026-12-06); the real cause found after deploy

99 tests pass on my checkout. The design (one set of member quotes, fetched
with the provider's path batch only, one fetch at a time, served from the
last set) is sound, but in production every request still answered from
stored closes with "Latest prices couldn't be fetched".

**Cause, checked against the provider with the key (read-only, nine calls):
neither provider serves more than one quote per call on our plans.**

| Request | Answer |
|---|---|
| FMP `/stable/quote/AAPL,MSFT,NVDA` (path batch), and with 100 symbols | 404 |
| FMP `/stable/quote?symbol=AAPL,MSFT,NVDA` | 200, empty list |
| FMP `/stable/batch-quote`, `/stable/batch-quote-short` | 402 |
| FMP `/stable/quote?symbol=AAPL` | one row, with market value, previous close and time |
| Alpha Vantage `REALTIME_BULK_QUOTES`, real-time and delayed | "key is not entitled", sample data discarded |

So `FMPClient.get_quotes_batch`'s first phase has been failing for every
chunk, and every quote in the app has arrived one symbol per call. 522 members
is 522 calls per refresh. That explains the 20-second cold fetch and the rate
limit earlier; the comments in `fmp_client.py` describing a working batch of
100 are out of date.

**State of the movers route now:** it always ranks from stored closes (through
Dec 2, unscreened, so PARA and ANSS are in Bottom 3) and each request makes
six failing provider calls. Nothing in the app calls it. Left as it is.

**A decision for Jimmy**, put to him 2026-12-06: (1) pay for a provider plan
with bulk quotes; (2) rank from daily closes kept current by a daily job
(issue 33), so the ranking is as of the last close; (3) 522 single calls
paced under a rate limit we do not know. The builder is told to build none of
them yet. E3 and E4's chart do not depend on this.

### E3 rebased as PR #424 at f35f3b8, and the E4 plan (2026-12-06)

#424 fixes the card height (one line, truncated) and the collected points (no
largest-companies flash for a returning user with holdings; one Today load;
the keyboard moves to the price field). Checked on my simulator: the cards are
one height. It conflicts with main again, because E2c merged during its
rebase; one more rebase and an `openapi.json` refresh are needed, then ios-ci
and the contract check.

E4 plan (the panel) given the go-ahead. Condition: E4 does not merge while the
movers route answers stale and unscreened; either Jimmy's decision lands and
the route is fixed, or the stocks section is switched off from the backend
(the sp500 entry's `members` set to none). Asked for fund short names of the
form "Semis · SOXQ" so a truncated card name keeps its meaning.

### E3, PR #424 at f93af4e: merged as 8a8bfd6; #425 merged as 35f635f (2026-12-06)

#424: 399 app tests pass on my checkout; the contract check, the Postgres
check, the iOS package tests and the simulator build are green. On my
simulator: cards one height; Add from Your stocks has no price field.
The builder's fixes for the largest-companies flash and the keyboard focus
are in; I confirmed neither on a real account (none exists).

#425: a failed member-quote fetch is not retried by the next request (the
cadence is timed from the last attempt); 34 tests pass on my checkout.

**Stored market values for the 522 members** (production, read-only): 11 have
none; read between 2026-08-31 and 2026-12-06, median 2026-11-03, 357 older
than 30 days. Nine are under $1 billion by the stored value: PARA ($2.2M),
SBNY ($7.6M), SAVE, AIV, PINE, FMC, FRC, BMBL, JBLU. A stored screen would
catch PARA and SBNY. It would not catch ANSS (stored $32.9B, no current
quote, ranked at −96.95% on the stored path). Members' stored daily closes:
149 through Dec 4, 2 through Dec 3, 328 through Dec 2, 10 through Dec 1; 516
of 522 have any.

E4 (the panel) is being built. It will not merge while the sp500 ranking is
stale and unscreened, unless the stocks section is switched off from the
backend.

### The movers route blocks the server; E4 draft #426 reviewed early (2026-12-06)

**Found by the builder while building E4:** a 5Y movers request stalled every
other request for 33 to 50 s. The route is `async def` and runs its
stored-price queries on the event loop. My read-only timings of the same
queries in the database, pages warm: last stored day per member 0.30 s (0.04 s
with a 30-day look-back); splits after the start 1.23 s for 5Y and 1.26 s for
10Y; every split ever recorded for the 522 members, one scan, 1.24 s (525
rows); 2,994,901 stored rows in all. So even warm a long range holds the loop
about 1.7 s; cold it was the 33 s.

Told the builder to fix it in its own PR: queries off the event loop; a
30-day look-back; the members' splits loaded once a day and applied in
Python, with no new index; and in the same PR the sp500 entry's `members`
set to none, so the app stops offering the stocks section until Jimmy
chooses how the ranking gets prices.

**E4 draft, PR #426 at 8a4c9b2:** 408 app tests pass on my checkout. On my
simulator, Nasdaq Composite card: 1D header and New York time right; 1M
−6.02% (route −6.022%); slide read-out "Nov 20 · 22,617.73 · −12.12% since
Nov 4" equals the series; hold-and-slide "Nov 11 – Nov 25 · −7.38%" equals
23,585.80 ÷ 25,466.19 − 1; zoom and reset work with no request. One change
asked: while zoomed the header still describes the whole range. Not yet
checked: the S&P card (it calls the movers route), disabled ranges, the
method card, dark mode, large text.

### The movers fix, PR #427 at 335647d: merged as 65b86a1 (2026-12-06)

Every stored-price query of the route runs off the event loop; the last
stored day looks back 30 days; the members' splits are read once a day and
applied in Python (no index); the sp500 entry's `members` is none with the
note "Livermore isn't ranking this index's stocks yet.", and `preview=true`
still ranks for a caller who asks. 105 tests pass on my checkout.

After deploy, one `preview=true` call per range a minute apart, with `/health`
and a chart request alongside: 1M 2.01 s (first call), 5Y 0.36 s, 10Y 0.29 s;
`/health` stayed at 0.16 to 0.24 s and the chart at 0.40 to 0.43 s. The stall
is gone. The default answer and the catalogue both carry the note, so the app
will not call the route.

The preview answers remain the stored fallback (through Dec 2, unscreened):
that is the decision waiting on Jimmy.

### E4, PR #426 at cc60b23: ready, one fix asked before merge (2026-12-06)

408 app tests and 75 backend tests pass on my checkout. On my simulator (the
14:28 build): the S&P 500 panel shows 7,297.07 ▼1.47% from the previous close
to "Dec 4, 4:45 PM" (New York), the dashed line at the previous close, and
"Livermore isn't ranking this index's stocks yet." with no movers call; 10Y
shows ▲232.90% from Dec 2, 2016, equal to the route and to my outside check;
the method card states the basis and the arithmetic. The builder's
screenshots show the disabled range with its reason, a fund panel, dark mode
and large text.

**Held for one thing (R29, R35):** on 10Y the read-out says "Oct 5 · 3,783.28
· +72.60% since Dec 2". The value is the close on 2022-10-05 and the
arithmetic is right, but neither date carries its year. Asked for the year
wherever the range spans more than one calendar year.

### E4, PR #426 merged at d776b51 (2026-12-06, main `30cc8cf`)

The year fix arrived at d776b51. On my simulator the S&P 500 10Y header reads
"10Y: Close on Dec 2, 2016 to Dec 4, 2026" and the read-outs carry the year:
"Feb 8, 2017 · 2,294.67 · +4.69% since Dec 2, 2016" and "Oct 7, 2025 ·
6,714.58 · +206.33% since Dec 2, 2016", both equal to the series and to my
arithmetic. 409 app tests pass on my checkout. The four required checks
passed; merged by squash. The deploy is live: the catalogue answers "Semis ·
SOXQ" and "Tech · XLK", `sp500` members is none, `/health` is ok.

## Slice E, delivery (2026-12-06)

**Merged:** #417 (E1), #418 (E1b), #420, #421, #423 (E2 and its two guards),
#424 (E3), #425, #427, #426 (E4). #419 and #422 were closed and replaced.

### The accuracy pass (production, read-only, after the last deploy)

| Check | Result |
|---|---|
| Every catalogue entry × every range (33 × 9 = 297 requests) | 295 drawn, 2 refused with a reason (SOXQ and XLC 10Y: stored prices start in 2021 and 2018) |
| Change = last ÷ first − 1, dates strictly increasing, no value at or below zero | Holds for all 295 |
| Chart's last value = the card's quote | Holds, except ^RUT on daily ranges: 2772.9 stored against 2772.9048 quoted, below what the app prints |
| Range change against an outside source (Yahoo closes), 1M to 10Y | 229 of 229 within 0.05 points of a percent |
| Every point of the 10Y line against the same source | 77,964 points. Largest difference per entry is under 0.2%, except ^VIX on 2026-02-06 (12.8%, on record since the backfill) |
| Anchor date per range, the same for every entry | 1M Nov 4; 3M Sep 4; 6M Jun 4; YTD Dec 31, 2025; 1Y Dec 4, 2025; 5Y Dec 3, 2021; 10Y Dec 2, 2016 |
| Every card's number and day move against the outside last two closes | 33 of 33 |
| Dates read off the chart on the phone against the series | Five: Nov 11, Nov 20 and Nov 25, 2026 (Nasdaq 1M), Feb 8, 2017 and Oct 7, 2025 (S&P 500 10Y) |
| A selected range's change | Nov 11 to Nov 25: −7.38%, equal to the series |
| Top 3 and Bottom 3 | Checked at E2 against my own ranking of all 522 members (1D, 1M, a past selection). The section is now switched off |

Two notes that are not defects: the ^VIX line is drawn on the S&P 500's
sessions, so three dates the outside source lists for ^VIX are not on it; XLE
has no stored close for Dec 3, and its series says so in a warning.

**Could not be checked:** a live session (it is Sunday; every last value is
Friday's close), the daily refresh's first real run (Monday 5:40pm New York),
and anything signed in.

### Speed (production, from this Mac; `/health` alone takes 0.21 s)

| Page | What it asks for | First call | Again |
|---|---|---|---|
| Today | catalogue | 0.25 s | 0.22 s |
| Today | four index cards' quotes | 0.79 s | 0.22 s |
| Today | six stocks' quotes | 0.58 s | 0.21 s |
| Today | moves, six stocks | 0.44 s | 0.24 s |
| Today | sectors | 0.22 s | 0.22 s |
| Today | largest companies | 0.41 s | 0.27 s |
| Trend panel | 1D | 0.39 s | 0.23 s |
| Trend panel | 1M, 1Y | 0.22 s | 0.21 s |
| Trend panel | 10Y (17.7 KB as sent) | 0.27 s | 0.26 s |
| Trend panel, all 33 entries | each range once | median 0.21 to 0.38 s | slowest 0.72 s (one 10Y) |
| Company page, opened before (AAPL) | overview, trend, filings, intraday, quote | 0.94 s slowest | 0.32 s slowest |
| Company page, not opened that week (ROL) | overview | **6.21 s** | 0.31 s |
| Company page, not opened that week (ROL) | intraday | 1.58 s | 0.21 s |
| Consider a trade, Plans, Ask | need a signed-in account | not measured | |

R36 to R38 hold for everything Slice E added: every route is under 0.5 s warm
and 2 s cold, and 10Y is 17.7 KB as sent against the 100 KB limit. The one
slow page is older than this slice: the first view of a company nobody opened
that week rebuilds its competitor ranking inside the request. That fix is
proposed and not started; it needs Jimmy's word.

Not timed: the company page's daily-price request, because that route writes
on production; the sentiment page, because a first view calls the language
model.

## Slice F (polish pass on the iOS app), from 2026-12-06

Jimmy asked for it after Slice E merged; the plan is `docs/REVAMP_PLAN.md` §6,
Slice F. He also said the planning session merges these PRs ("You merge
them"), Slice F only.

### F0, PR #428 at e25b87c: audit accepted, two fixes before merge (2026-12-06)

The builder audited every screen in scope on the simulator, light, dark and
the largest text size, and cited a skill rule for each finding. It set the
skill's own design-system answer aside (a cyan web landing page) under R42.

Checked by the planning session:

- Code citations hold: no reference to Reduce Motion anywhere; range pickers
  at 28, 32 and 34 points and a stepper at 38; 19 uses of the system's grey;
  13 different corner radii; one inline palette.
- Contrast recomputed from `Theme.swift`: system grey 3.29 to 3.44 against
  the 4.5 needed; caution text 3.12; white on the dark-mode blue 3.29; the
  green pill 4.44. The proposed values pass, with one correction: the green
  pill at a 10% tint is 4.59 on white but 4.36 on the page background, so the
  fix must be chosen from the worst background.
- On the planning session's simulator, with seven stocks, the AAPL tile on
  Today shows its ticker and no move (R35).

Rulings sent: all measurable findings go ahead; visible labels on the sign-in
fields are allowed under R40 with the placeholders' own words; "−0.0%" in red
becomes "0.0%" in grey wherever a value rounds to zero, with a test; the
tile-size rule itself stays a proposal; "which span the line covers" in Prices
you care about goes to Jimmy; Title Case from the API is out of scope.

Asked before merge: retake the proposed trend-panel pictures (they show a
large "Today" title that the direction does not cause; confirmed on the
planning session's simulator), state exactly what the Today tiles lose, and
add the rulings to the audit file.

**The proposed look, "Ledger", is with Jimmy:** section headers as small
capitals; a change as coloured ▲/▼ text without the tinted capsule; dark-mode
cards on the app's own surface; the panel chart with the company chart's area
fill. Nothing of it is applied before he answers, except the dark-mode card
colour, which is also a consistency fix.

### F0, PR #428 merged at d9f0255 (2026-12-06, main `881c10a`)

The two corrections arrived: the proposed trend-panel pictures were retaken
with the inline title, and the Today tile finding now says exactly what a
small tile loses. The rulings are at the end of the audit file. Docs only, 35
files under `docs/ios-polish/`; merged by squash.

### F1 plan approved (2026-12-06)

The builder traced the Today tile jump and the planning session confirmed it
in the code: the tile block's height is a third of the list's height, and the
list's height changes by about 52 points when the "Today" title collapses, so
the tiles are re-arranged; a narrow tile then drops its move. It is layout,
not data, so the tile-size rule is untouched.

Points added to the plan:

- The tile block's height changes only with the width or the size class. A
  move is drawn at 10 points or more or not at all; a tile too small for it
  still gives the move through VoiceOver, a tap, and "Show all".
- Green and red pills: no tint of the present green passes on the `well`
  background (best 4.33), and the red at 12% is 4.30 there. If a pill sits on
  `well`, the light green token itself becomes #00742F (one green
  everywhere); otherwise a lower tint is enough.
- The shared percent formatting must print exactly what it prints today for
  every value that does not round to zero, proved by a test over a sweep.
- The design-level fixes touch every screen, so this PR re-captures the whole
  audit strip set, light, dark and largest text.

### F1a, PR #429 merged at 4ec3390 (2026-12-06, main `f19edfe`)

The builder split F1 in two. F1a is the design-level set: readable greys on
Today and its sheets, a darker caution colour, a separate blue for fills under
white text, a lighter pill tint, a disabled button that looks disabled, hero
numbers that follow the text size, Reduce Motion, one card colour in dark
mode, one range picker, the payoff card's colours named in the theme, and
"0.0%" in grey for a change that rounds to zero.

Checked by the planning session: the whole diff; 414 tests on its own
checkout; the contrast figures (caution 5.37 and 4.56, white on the dark fill
5.03, green pill 4.61 on the canvas at a 6% tint, disabled button 4.88); the
strips for the panel and the company page; and the build on its simulator in
dark mode, where the 10Y header and change are unchanged (▲232.90%, "Close on
Dec 2, 2016 to Dec 4, 2026"). Pills sit only on the surface and the canvas,
so the green token stays. Launch to first content: median 2.01 s before and
2.08 s after, inside the measuring step. Tap to chart: 0.21 to 0.23 s before,
0.17 to 0.18 s after.

**One slip found, not user-visible, sent to F1b:** `Fmt.percentPoints` now
divides a percent value by 100 and multiplies it back before printing. That is
not exact: of 1,000,000 values tried, 1,355 print a different last digit
(7.525 gives "+7.52%" where the old code gave "+7.53%"). The function has no
call site today, and the market card's spoken change now uses the same
arithmetic as the pill beside it, so no number on screen changed. F1b adds a
percent-units entry that never divides, with its own sweep test.

Also for F1b: base it on main after this merge (same files), add the missing
`project_log.md` entry, and say whether the Buy and Sell buttons with white
on dark green (2.3) are reachable from a linked screen.

**Issue for the list (older than this slice):** change pills print a fraction
times 100 where the provider sent percent units. At an exact half in the
third decimal the last digit can differ from the provider's own rounding;
with five-decimal provider values that was 18 in 200,000 in the same trial,
about one quote in 11,000.

### Jimmy chose the look (2026-12-06)

"apply Ledger across the app." Sent to the builder with the order F1b, F4,
then F2 and F3, and the limits: through `LivermoreUI/Design` only; R39 to R44;
header buttons stay blue; the arrow stays; no token change is needed for the
coloured text (light: gain 4.69 at worst, on the well; loss 5.34; dark: loss
5.06 on the surface); every chart in scope listed with what changes. The
"1M" label idea was not taken up and stays unbuilt.

The builder had paused on a request for desktop access (most likely for the
accessibility pass); Jimmy allowed it.

### F1b, PR #430 merged at 4c4a74f (2026-12-06, main `a93e2f9`)

Today's own screens: the tile block's height no longer follows the list's
height, so the tiles keep their arrangement when the title collapses; a tile
shows its move from 40 by 34 points and never below 10-point type; cards,
rows and headers stack at accessibility text sizes instead of truncating or
breaking a character a line; tap areas of 44 points on the header buttons
without changing the layout; a mark in each weekly square so money in and out
is not told by colour alone; Cancel stays visible and the price pad has a
Done key on the Add sheet. It also carries the percent-units fix asked for
after #429, with its own sweep test, and the `project_log.md` entry.

Checked by the planning session: the whole diff; 418 tests on its own
checkout; the build on its simulator, signed out with six followed stocks.
The arrangement is the same before and after scrolling, the narrow AAPL tile
shows "-0.3%" where it showed only the ticker, and a tap 18 points below
"Add" opens the sheet. Launch to first content: median 2.02 s against 2.01 s
on main. The live VoiceOver pass was not run, for named reasons (no UI-test
target; the in-app dump is empty without an assistive client; the macOS
grant was not answered in that turn). It stays open for the next row.

**Found during this review, older than Slice F, waiting on Jimmy:** a sector
row in "Where money moved" can show a five-day figure for an older window
than the footer states. At 5:16pm Energy read +5.3%, the five sessions to
Dec 2 (outside source: +5.28%), because XLE's stored closes stopped at Dec 2,
while the footer read "through Friday, Dec 4" (it takes the newest date of
all sectors). After XLE was refreshed at 5:41pm it reads +2.0% (outside
source: +2.01%). The daily job from E1b should keep the eleven sector funds
current from Monday 2026-12-07; the row itself still carries no date.

### F1c added: a stale sector row shows its date (2026-12-06)

Jimmy, asked whether a sector row should show its own date when its figure is
older than the others: "Yes, show the date." Written into the plan as R45 and
sent to the builder as its own small PR: the marker only on rows that are
behind, the same in VoiceOver and on the sector sheet, the rule decided in
LivermoreKit with tests, a strip with one sector made stale. Ordered against
F4 by the builder, since both touch Today's views.

### F4, PR #431 merged at fa0229b (2026-12-06, main `31f513c`)

Ledger across the app: section headers as small-capital bylines on Today, the
sheets, Plans, Ask, Brokerage, sign-in and the password screens; a change as a
coloured arrow and figure with no capsule; every in-scope list and form with
its rows on the app's surface over its canvas (which closes the dark-mode
card colour on Account and Brokerage); one chart style, a 2-point line over a
fading fill, on the trend panel and Ask's chart, shared with the company
charts that already had it. The trend model, the two signal charts and the
Consider a trade history chart keep their own marks, because a fill would
hide the band or lines they exist to show. Footers on Plans, Account,
Brokerage and sign-in moved to the readable grey as well.

Checked by the planning session: the diff (with whitespace ignored, the
Account, Plans, Brokerage and sign-in changes are wrappers and styles only);
418 tests on its own checkout; the strips for the sector sheet and Plans; the
build on its simulator, where the panel shows the same numbers and dates, the
plain change text and the fill, with the dashed previous-close line still
visible. Contrast from the builder's screenshots: loss text 6.00 on the
surface and 5.68 on the canvas in light, 5.06 and 5.42 in dark; bylines 5.19
and 7.87. Launch to first content: median 2.03 s against 2.01 to 2.02 s.

Still open: the live VoiceOver pass. The builder's request for desktop access
(Accessibility Inspector and the simulator's host app) went unanswered twice.

Next: F1c, then F2, then F3.

### F1c, PR #432 merged at e31c818 (2026-12-06, main `e99a31f`)

R45: a sector row in "Where money moved" whose figures run to an earlier day
than the footer names shows that day under its figure ("to Dec 2"), says it
to VoiceOver, and shows it on the sector's sheet. Rows in step show nothing
extra. The rule lives in LivermoreKit (`SectorFreshness`) with five tests:
all on one date, one older, one with no date, none dated, a timestamp counted
by its day. No backend change. A debug argument moves Energy's date back two
days in the sample account for the screenshots; the figure itself stays live.

Checked by the planning session: the code; that the PR's fix commit is the
same patch it had already read on the builder's branch; 423 tests on its own
checkout; the strips, light, dark and largest text, with the marker on the
stale row only. The PR also carries a three-line tidy asked for after F4.

### F2 plan approved (2026-12-06)

Company page and Consider a trade, on the Ledger look, as one PR: the header,
signal rows, payoff card and reference cards stack at accessibility sizes
only; 44-point tap areas; the shared range picker on the company's Price
chart and the history chart; readable grey on News, Supply chain and the
chart axes; the News loading view on the app's canvas; Reduce Motion on the
scroll and the toast; a rounded zero drawn in the flat colour on Financials.
Conditions added: nothing moves at the default size; the colour rule uses the
decimals each line prints, with a test; News is captured only on the symbol
already cached, because a first view calls the language model in production;
no wording change.

### F2, PR #433 merged at cfb7d14 (2026-12-06, main `912fb41`)

Company page and Consider a trade on the Ledger look: the header, signal
rows, payoff card, price fields and reference cards stack at accessibility
sizes only; 44-point tap areas on the tabs, chips, steppers and ⓘ buttons;
the shared range picker on the company's Price chart and on the history
chart; readable grey on News, Supply chain and every chart axis; the News
loading view on the app's canvas; Reduce Motion on the tab switch, the scroll
and the toast; a change that rounds to zero drawn unsigned and in the flat
colour on Financials and the trend tiles, with a test that text and colour
agree for every formatter.

Checked by the planning session: the diff; 425 tests on its own checkout; the
strips for the Price tab and Consider a trade, with the same MSFT figures on
both sides; the build on its simulator, where the Price tab shows the shared
range track and the same numbers (−5.6%, −13.2% vs S&P 500). Launch to first
content: 1.99 to 2.05 s against 1.97 to 2.09 s. Wording: unchanged except a
signed zero.

### F3 plan approved (2026-12-06)

Plans, Ask, Account and sign-in, one PR: large-text stacking on Plans and
Account; 44-point tap areas on Ask's send button and source links and on the
password eye; the clipped sign-in subtitle; the logo at the largest size;
visible field labels with the placeholders' own words; Ask's sector picture
through the shared percent rule, with marks in its weekly squares. Conditions:
the PR opens against main after #433; no real question to Ask and no real
credentials while capturing; the privacy note keeps its place at the default
size.

### Backend defect found while reviewing F2: a sentiment score of 0 reads as its default (older than Slice F; waiting on Jimmy)

The builder saw MSFT's Risk score read 0/100 at 5:21pm and 30/100 afterwards
under the same "as of" time. Traced by the planning session and confirmed in
the database, read-only: the stored `risk_score` for that summary is 0. A
fresh summary returns the computed scores. A cached read goes through
`_load_cached_summary` in `apps/api/app/services/sentiment_service.py` (lines
202 to 210), which reads every score as `value or 50` and risk as `value or
30`, so a stored 0 comes back as the default. The cache lasts three hours, so
the first viewer sees 0 and later viewers see 30. One unexpired summary in
production has a zero score today (this one). Fix proposed, not started: an
explicit None check per score and a regression test that stores a zero and
reads it back. It is backend code, outside Slice F and outside the planning
session's merge authority.

### F3, PR #434 merged at 4476308 (2026-12-06, main `018b9d4`)

Plans, Ask, Account and sign-in: the Plans row and the Account rows put the
icon above the text at accessibility sizes; the Account name and email wrap;
44-point tap areas on Ask's send button and source links and on the password
eye; the sign-in subtitle is no longer clipped and the logo keeps to its tile;
each sign-in field has a visible label above it with the placeholder's own
words ("Email", "Password", "Name (optional)", "Type the password again"),
and the placeholder inside a labelled box is gone; Ask's privacy note follows
the conversation at accessibility sizes; Ask's sector picture uses the shared
percent rule and the weekly marks. A third commit makes the − and + step
buttons on Consider a trade the same height at every text size.

Checked by the planning session: the diff, all three commits; 426 tests on
its own checkout at the final head; the sign-in and create-account strips;
the sign-in sheet on its simulator, with nothing typed. A launch flag that
shows the Change password row in the sample account is compiled only in
debug builds. Launch to first content: 1.99 to 2.05 s against 1.99 to 2.15 s.

## Slice F, delivery (2026-12-06)

**Merged, seven PRs:** #428 (audit), #429 (design-level fixes), #430 (Today's
screens), #431 (the Ledger look), #432 (a stale sector row shows its date),
#433 (company page and Consider a trade), #434 (Plans, Ask, Account,
sign-in). `main` is at `018b9d4`. The app tests went from 409 to 426.

**What changed for a user:**

- Text that was hard to read now passes 4.5 to 1: grey text and chart axes,
  the amber "Sample data" line, white on blue in dark mode, the disabled
  button.
- Everything tappable has a 44-point tap area.
- At the largest text sizes nothing truncates a number or breaks a word a
  character a line on the screens audited; rows stack instead.
- One look: small-capital section headers, changes as coloured ▲/▼ text, one
  card colour in dark mode, one range control, one chart style.
- Reduce Motion is respected.
- Three truth fixes: a change that rounds to zero shows "0.0%" in grey, not
  "−0.0%" in red; a small Today tile keeps its move and the tiles no longer
  re-arrange when the title collapses; a sector row whose figures are behind
  the footer's date shows its own date (R45).
- Sign-in fields have visible labels.

**What did not change:** no section moved, no navigation changed, no number's
value changed, no backend code changed, no new request was added. Launch to
first content stayed at about 2.0 s and tap to chart at about 0.2 s in every
PR's measurement.

**Wording changes, all of them:** a signed zero ("−0.0%", "+0.0%", "−0.0
pts") prints unsigned; the screen reader says "unchanged, 0.00 percent" for a
zero change; "to Dec 2" on a stale sector row; the four sign-in field labels,
which repeat the placeholders' words.

**Not done:**

- A live VoiceOver pass on Today and the trend panel. The builder's request
  for desktop access went unanswered three times; the labels were checked
  from code only.
- Left by the builder, with reasons, in F3: Ask's "Also named" links keep a
  small tap area (a larger one would overlap its neighbours); at the largest
  text size the Ask field's placeholder truncates and a long email breaks
  inside the address.
- Not built, Jimmy did not take it up: a "1M" label by the line in Prices you
  care about.
- Nobody has seen any of this signed in on a real phone.

**Found on the way, older than this slice:**

- A percent helper that divided by 100 and multiplied back (fixed in #430).
- A sector figure for an older week than the footer said (fixed in #432).
- A sentiment score of 0 read back from the cache as 30 or 50 (backend; not
  fixed; waiting on Jimmy).
- Change figures print a fraction times 100 where the provider sent percent
  units; about one quote in 11,000 can differ in the last digit.

The planning session's authority to merge Slice F PRs ended with #434.

## After Slice F: the sentiment zero-score fix (2026-12-06)

Jimmy: "Yes, fix the zero-score bug and you merge it." Sent to the builder as
one small backend PR: read each of the nine scores with an explicit None
check; look for the same pattern on the save side, in the scoring service,
the route and both clients, and list what is found; a regression test that
stores zeros and reads them back, shown failing on main; no migration, since
the stored values are right. The planning session merges this PR only.

### PR #435 merged at 48eb3b3 (2026-12-06, main `138725a`), deployed

`_load_cached_summary` now reads each of the nine scores through a helper
that gives the default only when the stored value is NULL. Nothing else
changed: what NULL means, the cache length, the scoring, the response shape.
No migration. The builder found the pattern nowhere else in the sentiment
path, backend or clients.

Checked by the planning session: the diff; 18 sentiment tests on its own
checkout; the new test against main's version of the service, where it fails
with `assert 30 == 0`, and against the fix, where it passes; the backend
checks. Railway shows the commit deployed and `/health` answers.

**Not shown on production by a read:** at the time of the deploy no sentiment
summary was cached and unexpired (0 rows, read-only query), and opening one
would have called the language model. The regression test is the proof. The
planning session's authority covered this PR only.

## Slice G (Your trading: behaviour and performance on the phone)

Asked by Jimmy on 2026-12-11; plan agreed the same day: "yes start building
all G1/G2/G3, no need to ask, IOS: Livermore build, you approve and merge."
The planning session merges Slice G's PRs only.

**What the planning session read before writing the plan** (main `138725a`):
`services/trading_behavior.py`, `routes/snaptrade.py` (`/behavior`,
`/performance`, `/balance-history`), `routes/mirror.py` (`/timing`), the
website's `trading-behavior-panel.tsx`, `mirror-when-section.tsx` and
`/account/brokerage`, and the app's Brokerage and Account screens. Findings
that shaped the plan:

- Neither analysis route calls a language model.
- The app's `openapi.json` already holds all four routes; the app calls none
  of them.
- `/behavior` takes a date range and asks the broker on every call;
  `/timing` takes no dates, covers the whole record and is saved for an hour.
  The two blocks therefore describe different periods, which R50 makes the
  screen say.
- `/performance` and `/balance-history` return rows with no declared fields;
  the website tries several names for each. G3 declares them first.

**G1 handed to the builder 2026-12-11.** Rows, requirements R46 to R57,
defaults and what is left out are in `docs/REVAMP_PLAN.md`, Slice G.

### G1, PR #436: review (2026-12-11)

First commit `6b72d72`. Read by the planning session: the whole diff, the
strips, 442 package tests on its own checkout. Right as sent: the row on
Plans reads nothing until the screen is opened (R54, with a test), every
figure is the route's (R46), the win rate sits with both averages (R47), what
was left out prints all six lines (R49), each state has its own line (R55).

Sent back, all in the words and dates:

1. A range with sales and no buys (`round_trips == 0`, `total_buys == 0`,
   `total_sells > 0`) printed "You bought in this range but haven't closed a
   position yet". It is a common case on 1M: selling shares bought earlier.
2. "Every sale had its purchase in this range." printed with zero sales.
3. The range printed "Dec 11, 2025 to today", and the start date was worked
   out again at render instead of kept with the answer (R50).

Second commit `3b68537`: a state of its own for sales with no buys, a second
line for buys with earlier sales, "No sales in this range.", both dates
printed and stored with the answer (a test moves the clock and checks the
dates shown do not move), and the caution colour carried as a flag. 444
tests pass on the planning session's checkout. Driven on its own simulator
(iPhone 17e) as the sample account: the sales-only state, the loaded year,
the switch to 1M.

Left out by the builder and agreed: the website's "right more often than not
and still lost money" clause and its interpretive sentences on holding
(R48). The phone says only which side was held longer.

Noted, not acted on: the website prints "No trades in this window" for a
sales-only range (`trading-behavior-panel.tsx`, `total_buys > 0 ? … : "No
trades in this window."`). Nobody was asked to change it.

Not measured: how long `/api/snaptrade/behavior` takes. No real linked
account was available to the builder, and Railway's request log held no
recent call to the route.

### G1, PR #436 merged at d481d58 (2026-12-11, 11:50am PST)

The four required checks passed on `3b68537` after one re-run: GitHub had
cancelled the two iOS jobs because no macOS runner took them in 15 minutes
("capacity constraints"); no step had run. Merged by the planning session
under Jimmy's Slice G appointment. G2 and G3 handed to the builder.

### G2, PR #437: review (2026-12-11)

Commit `0f33b2d`; 453 tests pass on the planning session's checkout. Each
habit's title and "what the dollars are" sentence was checked against
`timing/classify.py` (`timing_outcome`) and `timing/report.py`
(`_leak_dollars`). Sent back, all words: titles that interpret instead of
saying what the definition tests ("recover" for a rise of 3% or more; "sell
for much less" for keeping under half the best gain; early entry without its
second half); the exit habits price only each position's last sale and the
entry habits only its first buy; "today" in the exit figure, which is priced
at the newest stored close; and one sentence saying the timing figures and
the ceiling are not to be added. The website carries the same titles and
"today"; nobody was asked to change it.

### G3: both broker routes are wrong today (found by the builder, 2026-12-11)

Checked by the planning session against snaptrade-python-sdk 13.0.3 on this
machine:

- `GET /api/snaptrade/balance-history` **returns nothing for every account.**
  `get_balance_history` reads `body["data"]`; the SDK's answer is
  `{history: [{date, total_value}], currency}`. The existing test passes
  because its mock invents a `data` key. The website hides the section when
  the list is empty, so nobody saw it.
- `GET /api/snaptrade/performance` reads the right key, and the website never
  finds the figure: the SDK's field is `return_percent` (percent units), and
  the page looks for `rate_of_return`, `return_rate`, `rate`, `value`. Every
  tile prints "—".

Ruled: G3a (backend) reads `history`, declares both responses, changes the
two tests openly and adds a regression test, logs row counts so production
can be read after a first real use. The website is not touched; once G3a
deploys its "Account value" section starts to render and its Performance
tile still prints "—". Verified against the SDK's types only; no real linked
account was available.

### G2, PR #437 merged at 2eae8d8 (2026-12-11, 12:17pm PST)

Fix commit `7bde7c0`: the five titles as the definitions test them, the
last-sale and first-buy wording, the priced-at close in the exit sentences
(with a no-date case), the not-to-be-added sentence, and the habit table's
first column split into short lines. 453 tests on the planning session's
checkout; driven on its simulator as the sample account; four required
checks green. One gap carried into G3b: the ceiling names three parts and
the block shows figures for two (fees is missing).

### G3a, PR #438: review (2026-12-11)

`42e2a7e` reads `history`, declares `ReturnRateView` and `BalancePointView`,
rebuilds the two tests' mocks from the SDK types. On the planning session's
checkout the four changed or added tests fail against main's service file
and pass on the PR. `435f7e7` adds a row count per account at INFO and the
body's key names at WARNING when the expected key is missing. Still owed
when this was written: non-finite values read as None. Web tests that touch
the brokerage page pass (43); `brokerage-page.test.tsx` mocks invented
shapes at three lines, listed in the PR, not edited.

### G3a, PR #438 merged at 4c157bd (2026-12-11, 1:30pm PST), deployed

Added after review: `8968ba3` reads non-finite values ("NaN", "inf") as None
in both readers and warns only on a body that has keys but not the expected
one; `68f4207` merges main in (the branch conflicted with main after #437;
the merge changes nothing under `apps/api` beyond `8968ba3`). On the planning
session's checkout: 98 tests in the service file, 453 package tests, 211
routes. All four required checks green; the iOS package tests waited about
25 minutes for a macOS runner.

After the merge: Railway SUCCESS on `4c157bd`, `/health` 200, production's
`openapi.json` declares `ReturnRateView` and `BalancePointView` on the two
routes, both answer 401 signed out.

**Not verified, and cannot be without a linked account:** that a real broker
answer has the shape the SDK's types describe. The routes log a row count
per account at INFO and unexpected key names at WARNING; read Railway's log
after the first real use.

**What the website shows differently from this deploy:** "Account value" on
`/account/brokerage` starts to render for accounts whose broker reports a
history. Its Performance tiles still print a dash (the page looks for field
names the broker does not send, and guesses the unit). Left for the website
revamp.

### G3b, PR #439 merged at dc43486 (2026-12-11, 2:00pm PST)

First commit `595ca4a`: the broker's return figures per account and
timeframe, one account-value line per account (never summed, other
currencies named, null days counted), and the headline's three parts. The
builder also found the sample's ceiling had been built by hand ($2,500.15,
counting both halves of fills); `recoverable()` counts a material exit gap
above zero, fees and the buy half only, so the fixture became $2,382.85 and
its test was changed openly. The planning session confirmed that reading in
`mirror/measurements.py`.

Sent back, all words: the ceiling sentence called fees a decision, and a
fees-only range read "up to $6.00"; a part floored at zero gave no reason;
"as of" read the broker's timestamp as a UTC day and could print tomorrow.
Fix commit `e041ca9`: 469 tests on the planning session's checkout; driven on
its simulator; four required checks green.

## Slice G, delivery (2026-12-11)

| PR | What | Merged |
|---|---|---|
| #436 | G1: the row on Plans, the record, what was left out | 11:50am PST, `d481d58` |
| #437 | G2: worth changing, timing over the whole record | 12:17pm, `2eae8d8` |
| #438 | G3a: backend reads the broker's figures as its SDK defines them | 1:30pm, `4c157bd`, deployed |
| #439 | G3b: the broker's figures on the screen, the headline's parts | 2:00pm, `dc43486` |

Every PR went back once for words or dates before merging; none for
structure. Package tests grew from 442 to 469.

**Not verified by anyone:** "Your trading" against a real linked account;
the shape of a real broker answer (SDK types only); how long
`/api/snaptrade/behavior` takes. After the first real use, read Railway's
log for `snaptrade: balance_history account=… rows=N`, `return_rates`, and
any `no 'history' in body; keys=` warning.

**Found on the website, not changed, for the website revamp:** Performance
tiles on `/account/brokerage` always print a dash and guess the unit; the
trading panel prints "No trades in this window" for a sales-only range; the
habit titles interpret ("recover", "a week early") and the exit sentence says
"today" for a figure priced at the newest stored close.

The planning session's merge authority for Slice G ended with #439.

## Stops

None.

## Your trading, first real use and the missing trades (2026-12-11, 5:06pm PST)

Jimmy opened "Your trading" signed in and reported two things: the analysis
should be clearer, better organised and lead to an action; and some buys and
sales are not in it. Nothing is changed yet. Proposed to him as Slice H, not
answered.

**Production log for that visit (paths, status and duration only):**

| Route | Status | Time |
|---|---|---|
| `/api/snaptrade/behavior?start_date=2026-11-11` (1M, asked first) | 200 | 1.4 to 1.8 s |
| `/api/snaptrade/behavior?start_date=2026-06-11` and `2025-12-11` | 200 | 1.4 to 1.8 s |
| `/api/mirror/timing` | 200 | 9.3 s |
| `/api/snaptrade/performance` | 200, but the broker call inside it failed with 403 | 0.5 s |
| `/api/snaptrade/balance-history` | 200, same 403 inside | 0.4 s |

The 403 is swallowed in `get_return_rates` / `get_balance_history`: the route
answers 200 with an empty list, so the phone cannot tell "refused" from "none".
Why the broker refused is not known.

**Where a buy or a sale falls out of the analysis (read in the code on main `dc43486`; sizes on his account not known, I cannot read it):**

1. **The range cuts the purchases off.** `snaptrade_behavior` passes
   `start_date` to the broker, so purchases before the range are never fetched.
   A sale inside the range of shares bought before it has nothing to match and
   is left out of profit, win rate and holding time (`trading_behavior.py:330`).
   On 1M that is every sale of anything held longer than a month.
2. **Option trades are not modelled.** `BrokerActivity` keeps `symbol` only and
   drops the SDK's `option_symbol` and `option_type`. An option row with no
   stock symbol is skipped with no count (`trading_behavior.py:273`); one that
   carries the underlying's symbol is matched against the shares as if it were
   shares, with no contract multiplier. `OPTIONEXPIRATION`, `OPTIONASSIGNMENT`
   and `OPTIONEXERCISE` are ignored, so an option that expired worthless never
   counts as a loss. Which of the two shapes his broker sends is not known.
3. **Shares that arrived without a buy.** `_side()` knows BUY and SELL only.
   `REI` (dividend reinvestment), transfers in and assigned stock are not
   purchases to it, so the later sale has no purchase.
4. **Short sales.** `SELL_SHORT` is read as a sale with no purchase (left out)
   and `BUY_TO_COVER` as a new purchase that stays open for ever.
5. **The broker's feed is a day behind and Livermore stores nothing.** The SDK
   documents activities as "cached and refreshed once a day". No table holds
   trades (`snaptrade_users` and `trade_plans` are the only related tables).
6. **One account failing is silent.** `list_activities` raises only when every
   account fails; one failed account is logged and its trades are absent.
7. Rows with no price or no units are counted as a buy or a sale and never
   matched. A stock with a split that does not reconcile is left out whole
   (this one is already on screen).

The screen's "What was left out" names only items 1 (as "opened before this
range") and 7's split case. Items 2 to 6 are invisible to the user.

## Slice H (agreed 2026-12-11, "Yes, build Slice H")

Plan: `docs/REVAMP_PLAN.md` §6, Slice H. Builder "IOS: Livermore"; the planning
session reviews and merges Slice H's PRs only.

### H1a, PR #440: review at a90e2d6 (sent back)

Suite on the review checkout: 3,575 passed, 21 skipped (Python 3.9). The
structure is accepted. Three defects reproduced on the branch:

| # | Input | Result on the branch | Should be |
|---|---|---|---|
| 1 | Shares of AAPL, plus an option buy and sale carrying the open/close marker and no contract ticker | The option sale is matched against the shares: one round trip, 150 → 4, −$146.00 | `unknown_instrument` |
| 2 | Two MSFT buys, then `TRANSFER_OUT` with no units | Both buys used up, 100 units `transferred_out` | `no_units`, nothing touched |
| 3 | NVDA 100 @ 50, a reinvested 0.5 @ 55, sale of 100.5 @ 60, a 10:1 split between; history already restated by the broker | Reconciler applies the split; realised $5,527.50 | $1,002.50; history left alone |

Also asked for: the three calls that were queued behind the builder's turn
(`no_date`, `expired_no_record`, `side_inferred`), and three more counts on the
shape log line. Noted, not blocking: raw contract tickers in the top-symbol
lists until H2a; each reinvested lot is its own round trip (decide after his
REI count is known).

### H1a, PR #440: merged at ef381ea (2026-12-11, 5:58pm PST), deployed

Fix commit 2d150c6. Re-run on the review checkout: the three cases above now
give `unknown_instrument` with no round trip; `no_units` with nothing touched;
`broker_restated` at $1,002.50 (and the unadjusted version `adjusted`, also
$1,002.50). An option past its expiry with no closing row is
`expired_no_record` after a three-day grace (accepted: the broker's feed is a
day behind and a Friday expiry would otherwise be flagged over the weekend).
An undated sale is `no_date` and adds to no range. Suite 3,587 passed, 211
routes; four required checks green on 2d150c6. Railway SUCCESS on ef381ea,
`/health` 200, production `openapi.json` declares `TradeCoverageView`.

**Live now, before the phone catches up (H2a):** the phone on main still says
"opened before this range" (no longer the meaning) and prints raw contract
tickers in "Traded most". The website panel's twelve-month numbers changed to
the corrected ones.

**To read after Jimmy's next visit:** `snaptrade: activity_shape` (one line
per account) and `mirror: timing phases`.

### H1b, PR #441: merged at 8188dcd (2026-12-11, 6:40pm PST), deployed

`GET /api/snaptrade/trades` (every buy, sale and option event in the range
with its status, reason, units matched, realised result, and `split_factor`
when the row is shown restated) and `GET /api/snaptrade/broker-figures`
(returns and values in one answer, with each refusal named per account and
per figure, `kind` refused for 401/403 and failed otherwise). `/performance`
and `/balance-history` are unchanged for the website.

Sent back once at 9399a9e for two gaps, both fixed in 0cc730c with tests:
a contract whose only row in the range is its expiry had no option parts
(1M view of an option bought in September that expired Nov 20 listed as
`AAPL261120C00150000`); `/trades` showed split-restated units and price with
no sign of it. Suite 3,594 passed; four required checks green on 0cc730c;
Railway SUCCESS on 8188dcd, `/health` 200, both paths in production
`openapi.json`.

No `activity_shape` line in the production log yet: nobody has opened the
screen signed in since H1a deployed.

### H2b, what an action is (settled 2026-12-11)

The builder found two facts that rule out a tappable action today: a kept
trade cannot lack a price (`trade_plans.entry`, `give_up`, `target` are
`nullable=False`), and the trade screen reads only as a purchase. H2b ships
the step as one sentence. H3 (a target and give-up price on a stock already
held) was put to Jimmy and is not agreed.

### H2a, PR #442: merged at 7dd3ac9 (2026-12-11, 7:20pm PST)

The phone now leads with the answer (dates, realised result, closed trades,
win rate with average win and loss), then "N buys and sales read from your
broker, N left out", which opens the list; the largest reason; any unread
account; "Read at …, your broker's history starts …". The trade list loads on
tap, with All and Left out, and each row's status in words. The broker's
figures come from one read and a refusal is said as a refusal.

Sent back once at bedee8b for six points of wording, all fixed in b1716c1:
"Most of them" said when not most; the split reason unclear, and one line
still saying "during this range"; the left-out section stating each fact
twice; a partly matched sale reading as fully counted; "Your broker refused"
naming the wrong party, with a Try again that cannot help; no account named
on a list row when there are several. 483 package tests on the review
checkout. Driven on the review simulator from the builder's `dd-h2a` build:
the answer, the count line into "Trades left out", the left-out section, the
refused figures. Four required checks green on b1716c1; the two iOS jobs
waited about 25 minutes for a macOS runner.

Not verified: a real linked account; a physical device.

### H2b, PR #443: merged at b4c77fb (2026-12-11, 8:00pm PST)

"What to change": up to three items by price (Target, Give-up price, Entry
price); each habit its own fact with count, dollars, a what-if label and its
dates, and a row that opens the trades behind it; the step is one sentence
with no control. Below it "Every trade in this range", then five collapsed
details. The screen opens on 1Y.

Checked against the backend: the exit gap shows only when `is_material` (1%
of gross sold, `measurements.py`) and its dollars are above zero; buy fills
when `remedies` holds `entry_timing`, priced as `(fill − mid) × units`; each
timing habit by its own `n` and `dollars`. Dollars inside an item are never
added (test `notAdded`).

Sent back once at b634b6e for five points, fixed in d5e31c3: a timing habit
was offered on any amount over $1 (now needs three or more trades, a default
set in review); the step's arrow was in the accent colour of controls; the
sample gave two history start dates (2024 and 2025); "What to change" and
"Worth changing" read as the same thing (the detail is now "The most it could
come to"); one what-if missed "on average". 491 package tests on the review
checkout; driven on the review simulator from the rebuilt `dd-h2b` (stored
timing, timing held 60 s, nothing material, the Entry item, the renamed
detail). Checks that ran on d5e31c3 were green; the API-agreement check did
not run (no API file in the PR).

### H4, polish pass (asked by Jimmy 2026-12-11, briefed 8:00pm PST)

"you should also apply ui-ux-promax skill on this page once finished to polish
it". Written into the plan as H4 under Slice F's rules R39 to R44; the builder
has the brief. Two things seen while driving and passed on for the audit: the
floating tab bar covers the last lines of the answer block at the default
scroll position, and an item's title scrolls under the navigation bar while
its card is still on screen.

### H4, PR #444: merged at bd16ef0 (2026-12-11, 8:38pm PST)

The polish pass, audited against the `ui-ux-pro-max` checklist: 15 findings,
8 fixed, 4 passed with no change, 3 left with reasons (the floating tab bar
over the answer's last lines at first paint, as on Today and Plans; the hero
figure's fixed size, an app-wide Slice F token; nothing else).

Sent back once at d79a019. On the review simulator the "44-point" detail
headers took a tap only at the label's own height (taps 13 points above and
15 below did nothing), and the five collapsed headers sat 81 points apart.
Fixed in 8b4363b: taps 17 points above and below toggle; the headers sit 44
points apart, 50 after the first. 491 package tests; checks that ran on
8b4363b green.

### Slice H, delivery (2026-12-11)

| PR | What | Merged (PST) |
|---|---|---|
| #440 | H1a: whole-history matching, options, every trade counted | 5:58pm, deployed |
| #441 | H1b: `/trades`, `/broker-figures` | 6:40pm, deployed |
| #442 | H2a: answer first, the trade list | 7:20pm |
| #443 | H2b: "What to change", details collapsed | 8:00pm |
| #444 | H4: polish pass | 8:38pm |

Every PR went back once. H1a for three defects reproduced on the branch;
the rest for words, small gaps, or a fix that did not hold on the simulator.
Production `/health` 200 at close. No `activity_shape` line in production:
the slice is unverified against a real account.

## H3 (agreed 2026-12-11, "yes, build H3")

A target and a give-up price on a stock already held. Plan §6, H3. Who merges
H3's PRs was asked of Jimmy and is not assumed.

### H3a, PR #445: reviewed, ready at 987265e, NOT merged

`trade_plans.origin` (`considered` | `holding`, nullable, additive). For a
holding `entry` is the price now when the two prices are set and moves with
them (`price_now` on PATCH), so give-up < entry < target holds for every
stored row and is the "judged against the price now" rule; the broker's cost
is `entered_price` and may be empty. Run directly on the review checkout: a
holding with the give-up above cost is accepted; the same prices as a
considered trade are refused; no cost accepted; entry ≠ price now, watching,
a call, give-up above the price now each refused. Suite 3,611 passed.

Sent back once: the reminder e-mail said "the shares you hold" (now "you
recorded as held"). Fixed alongside, with its own test: for a considered
trade already in progress the e-mail printed the planned entry as "entered
at" instead of the recorded price; the monitor is off in production.

Limits the contract sets for H3b: `quantity` is a whole number, so a
fractional holding is sent with no quantity and never rounded; `horizon` is
required and must not be a silent default.

### H3 prerequisite, PR #446: reviewed, ready at 12ca6e7, NOT merged

The positions route dropped the broker's `instrument.kind` and the account's
`data_freshness.as_of`, so the phone could not tell an option from shares or
give the broker's time for shares and cost. Two additive optional fields on
`BrokerPositionView`; the website reads the same route and ignores extra
keys. Checked against the SDK on this machine. The SDK types a stock as
`"stock"`; the repo's production capture of 2026-08-27 carries `"equity"`,
so `kind` is passed through with no mapping. Suite 3,596 passed.

Counted as a share holding in H3b: stock, equity, etf, adr, cef. Not counted:
option, crypto, future, mutualfund, cfd, other. Any other or missing kind on
a non-cash holding: no count shown.

### H3a #445 and the positions PR #446: merged 2026-12-11, 10:44pm PST

Jimmy: "Merge both". #445 at 123a78e, then #446 at 1334a98, each at the head
reviewed with the four required checks green. Before the second merge, main
plus #446 was built on the review checkout: the API-file check printed the
same 15 lines with and without it (those lines are this machine's older
libraries, and appear on main alone too), and 151 tests in the three affected
files passed.

Production: Railway SUCCESS on 1334a98, `/health` 200, `openapi.json`
declares `TradePlanView.origin`, `TradePlanUpdate.price_now`, and `kind` and
`as_of` on `BrokerPositionView`. No database error in the log since the
deploy.

**Not confirmed: that `trade_plans.origin` exists in the production
database.** The startup step that adds it swallows its own failure and logs
nothing, and no `/api/trades` request has come in since the deploy. If the
column were missing, every `/api/trades` read would fail (the model selects
it), which the phone makes at launch. Evidence it is there: CI's Postgres
smoke test ran the same statement on real Postgres for #445. A direct
read-only look at the database from the planning session was refused by the
permission guard and was not retried. **To settle it:** read the HTTP log
for the status of the first `GET /api/trades` after 2026-12-12 06:44 UTC.

**Column check settled (2026-12-11, 10:48pm PST).** Jimmy opened the app.
Railway's HTTP log: `GET /api/trades` 200 in 168 ms at 2026-12-12 06:48:26
UTC, served by the deployment of 1334a98 (created 06:44:10, container started
06:44:26; the earlier ones are REMOVED). The model selects `origin`, so a 200
means the column is in the production database. `GET /api/snaptrade/positions`
200 in 2.8 s three seconds later. No error line since the deploy. He did not
open "Your trading" on this visit (no `/behavior` call), so there is still no
`activity_shape` line.

## Your trading on a real account, second visit (2026-12-11, 10:49pm PST)

Jimmy opened "Your trading" signed in, on deployment 1334a98, with a phone
build that has H2a and H2b (it asked for 1Y first and used `/broker-figures`).

| Request | Status | Time |
|---|---|---|
| `/api/snaptrade/behavior`, 1Y, fresh whole-history read | 200 | 5.3 s |
| `/api/snaptrade/behavior`, 1M then 6M, from the hour's store | 200 | 1.2 s, 0.9 s |
| `/api/snaptrade/trades` | 200 | 1.0 s |
| `/api/mirror/timing` | 200 | 8.8 s |
| `/api/snaptrade/broker-figures` | 200 | 0.6 s; both figures refused, 403 |
| `/api/trades`, `/api/trades/reminders` | 200 | 22 ms, 14 ms |

Against the first visit (5:06pm): the first read of the record went from
1.4–1.8 s to 5.3 s (it now reads the whole history, once an hour); a range
switch went from 1.4–1.8 s to about 1 s with no broker call; timing 9.3 s to
8.8 s.

**The shape line is not in the log, and cannot be.** `app/main.py` configures
no logging, so the app's own loggers emit WARNING and above only. None of
`snaptrade: activity_shape`, `trade_history: read`, `mirror: timing phases`
(H1a) or `snaptrade: balance_history … rows=N` (G3a) has ever reached
production. The plan named a log line as the check on option handling
without checking that INFO is emitted: a planning miss. The builder has been
asked for a small PR that makes those lines visible. Until it is merged, the
only evidence of how his real rows were read is what his own screen says
(the count line, the reasons with their counts, the trade list).

### H3b, PR #447: reviewed at a24ca57, one line asked for

Built to the plan. 505 package tests on the review checkout. Read
`HoldingPrices.swift` and the view; arithmetic on the strip checked by hand
(AAPL give-up: (325.08 − 338.65) × 25 = −$339.25; −$828.00 against a cost of
$358.20). Driven on the review simulator: "2 of your 3 share holdings have no
kept trade."; with an unknown kind, no count row. Asked for: the fallback
sentence said a count is withheld for "a kind the app does not count", which
is not the condition.

### Logging, PR #448: sent back for scope at 9fec829

The fix put one INFO handler on the whole `livermore` logger tree, which
would switch on 54 lines, among them `chat_refusal` with the first 120
characters of a user's chat message, and e-mail recipients and subjects.
None of that was asked for. Narrowed to the loggers the three lines use
(`livermore.snaptrade`, `livermore.trade_history`, `livermore.mirror`).
Whether production should record chat text is Jimmy's decision and is left
off.

### Logging, PR #448: merged at 71ff116 (2026-12-11, 11:25pm PST), deployed

Narrowed in e784b06 to three loggers: `livermore.snaptrade`,
`livermore.trade_history`, `livermore.mirror`. Run directly on the review
checkout: the three INFO lines and a WARNING each print once; INFO from
`livermore.chat`, `livermore.email` and httpx prints nothing. Suite 3,619
passed. Railway SUCCESS on 71ff116, `/health` 200. The deploy emptied the
hour's history store, so Jimmy's next visit to "Your trading" is a fresh read
and will write `snaptrade: activity_shape`.

**Left off on purpose, Jimmy's to decide:** the rest of the `livermore`
tree's INFO lines, which include `chat_refusal` (the first 120 characters of
a user's chat message) and e-mail recipients.

### H3b, PR #447: wording fixed at 5b6c1f4, waiting on one check

506 package tests on the review checkout. Package tests and the Postgres
check green; the simulator-build job queued for a macOS runner since 07:05
UTC. To be merged when it is green (Jimmy: "keep working and finishing up
H").

### H3b, PR #447: merged at a38b5f2 (2026-12-11, 11:53pm PST)

The simulator-build job waited about 45 minutes for a macOS runner and
passed; every check that ran on 5b6c1f4 was green. H3 is complete: #445
(backend), #446 (positions carry kind and time), #447 (phone).

### H, where it stands (2026-12-11, 11:53pm PST)

| PR | What | State |
|---|---|---|
| #440–#444 | Slice H as planned, and the polish pass | Merged |
| #445, #446, #447 | H3: a target and a give-up price on a stock already held | Merged; backend deployed |
| #448 | The three INFO lines reach the production log | Merged, deployed |

**Open:** no `snaptrade: activity_shape` line yet. Jimmy has not opened "Your
trading" since the logging deploy (07:25 UTC). Until he does, option handling
and the `kind` words are unchecked against his real rows.

### Today: SGOV takes the largest tile (2026-12-12, 8:10am PST)

Jimmy: "on homepage, SGOV always shows as the biggest improvement, I think
it's inaccurate as SGOV is a interest-based ETF, and it's return is not higher
than others."

The price data is right; the measure is wrong for a fund that barely moves.
The tiles and the plain rows of "Prices you care about" order by
`move_pct ÷ range_pct` (`today_service.build_moves`). Production,
`GET /api/today/moves`, session Dec 11:

| | Move | Normal day (`range_pct`) | Ratio |
|---|---|---|---|
| SGOV | +0.050% (5 cents) | 0.022% (2.2 cents) | 2.24 |
| AAPL | −0.814% | 2.079% | −0.39 |
| KO | −1.051% | 1.913% | −0.55 |
| NVDA | +1.561% | 8.827% | 0.18 |
| SPY | +0.254% | 1.882% | 0.14 |

Over 2 is the largest tile and first place. One cent of SGOV is 0.45 of its
normal day. One day checked, not "always". Ruled out: overstated ranges on
ordinary stocks (S&P 500 mean absolute daily change 1.06% over the last 14
sessions, consistent with SPY's 1.88%).

From the code, not seen on production: on an ex-dividend session the move is
raw (`price ÷ (price − change) − 1`) while the normal day is
dividend-adjusted, so the payout reads as a fall.

Sent to the builder with Jimmy's go ("Yes, send both"):
1. No ratio when `range_pct` is under a floor (0.25% of price, the planner's
   estimate; the builder is to check it against stored bars). Smallest tile,
   plain move, sorted after rated ones, worded so it does not read as missing
   data; the "Unusual today" note updated.
2. After an ex-dividend session is stored, the move with the payout added
   back (`price_bars.dividend_amount`). In-session only if something already
   stored or fetched gives the payout; no new provider call, nothing guessed.

No merge authority: the PR merges when Jimmy names it.

### Today floor, PR #449: reviewed at 6d9b236, sent back (2026-12-12)

One PR for both fixes. 8 backend tests and 511 package tests pass on the
review checkout; hand-built rows behave (0.022% floored, exactly 0.25% rated,
ex-dividend session corrected, floored after rated in `rank`). CI was still
pending when reviewed.

The builder's measurement (production, 30 symbols): SGOV 0.022%, **SHY
0.207%**, then TLT 1.48% and up. A 0.25% floor would stop rating SHY, whose
rating is not misleading. In-session nothing stored or fetched names a
payout, so the ex-dividend correction applies only once the session's bar is
stored.

Sent back:
1. Floor 0.10% (`MIN_RANGE_PCT = 0.001`), between the two measured figures.
2. The planner's brief was wrong on the ex-dividend day: adding the payout to
   `move_pct` makes Today show a different day's change from every other
   screen. `move_pct` stays raw; only `ratio` uses the corrected move; the
   row says "rated with it added back".
3. A demo argument and a strip: nothing in the PR has been seen on a screen.

Not verified by anyone: whether production's bars carry `dividend_amount` on
the ex-dividend day.

### Today floor, PR #449: passes review at 6158af6 (2026-12-12, 8:36am PST)

Floor 0.10% (`MIN_RANGE_PCT = 0.001`; SHY's 0.207% is rated, with a test).
`move_pct` is the raw price move; only `ratio` uses the payout-corrected
move; the row reads "ex-dividend, $0.91 a share; rated with it added back",
or without the last clause on a floored row. The tile does not carry
"ex-dividend" (no room for a fourth line); accepted. Two layout faults the
screen showed were fixed in the PR (sector rows broke the ticker at the
largest sizes; the ex-dividend line sat on a dashed underline).

Checked: diff since 6d9b236; 11 backend tests in the new file; 511 package
tests; the three strips; the builder's `dd-today` build on the planner's
simulator with `-demo -demoTodayFloor`.

Seen on that screen and not part of this PR: several sample stocks (COST,
GOOGL, META, AMZN) show "normal day from Dec 9" or Dec 10 while the market's
last session is Dec 11, so production's stored daily prices are one to two
sessions behind for them.

Not verified by anyone: `dividend_amount` on production's ex-dividend bars.
Merges only when Jimmy names it.

### Slice I1, PR #450: reviewed at c51cfd4, sent back (2026-12-12)

`TimingView.episodes` (200 newest, `episodes_count`),
`after_exit_20d_from_entry`, `exit_gap.by_symbol`. 11 new tests and the full
suite (3,630) pass on the review checkout. Hand-built: the ring equals
compounding the result and the after-exit move (0.30 both ways). The sale
profile's sign is turned back on the phone (the website reads it negated).

Found with a closed, an open and a same-day position built by hand:
`analysis.episodes` holds still-open positions. Two consequences:
1. **On main today:** a setup row's win rate is `wins ÷ n` where `n` counts
   open positions, so 2 closed winners and 1 open position read 67%. Sent
   back: a count of positions with a result on the row, the win rate over
   that.
2. **On main today, phone copy:** "Measured on N of M closed positions"
   counts open ones. I3 rewords it; I1 adds the number still open, since
   `episodes` is capped and the phone cannot count it.

### Slice I2, PR #451: reviewed at afe9835, sent back (2026-12-12)

"The most it could come to" open and drawn: headline with "A ceiling, not an
expectation" under it, a numbered three-part bar with dollars and counts, a
two-sided sales bar, the fills strip, a by-stock table; each chart keeps its
sentences. 513 package tests pass on the review checkout; four strips read;
the builder's `dd-i2` build driven on the planner's simulator. Sits on #450.

Sent back, four small things:
1. By-stock rows showed "+$" in the loss colour and "-$" in the gain colour.
   No sign; each row says "Looks early" or "Well timed" as the bar does.
2. The "look early" side was drawn in the loss red. A what-if is not a loss.
3. Fees: "paid, not measured" → "what you paid; not a what-if".
4. At the largest text the headline shrank below its caption; it wraps.

### Slice I3, PR #452: reviewed at e6c5539, sent back (2026-12-12)

Timing open and drawn; "What to change" removed (section, text, ordering,
tests); the H3 row its own section under the answer. Sits on #450 and #451.
513 package tests pass on the review checkout. Outcome order, the two new
titles and the five setup tests checked against classify.py: all match.
Driven on the planner's simulator (`dd-i3`), including the new view of one
position's own figures (accepted in place of an evidence view that did not
exist per position).

The builder built I3 before the I1 and I2 reviews reached it. Sent back:
- From the I1 finding: say how many positions are still held and not drawn;
  reword the two coverage lines that call every counted position "closed";
  say that "None of the tests" includes positions still held; setups show
  how many positions have a result.
- New: the numbers under each profile chart are unlabelled (a headed table);
  the positions chart's scale labels do not grow at the largest text; stale
  comments naming "What to change".
- For I4: a legend drawn with the marks; spacing of the two top notes.

Also on #451: a commit cherry-picked from I3 removed `WhatToChange.swift`
by mistake (04f0352); dc465c8 restores it. Net change is one button style.

### Slice I, second round (2026-12-12, 9:15am PST)

- **#450 (I1) at 3f5e02a: passes.** `SetupRow.closed`, win rate over it;
  `TimingView.episodes_open` over every measured position. 3,633 backend
  tests pass on the review checkout. Merges when its iOS checks are green.
- **#451 (I2) at 484f795: passes.** Rows read "Looks early" / "Well timed"
  with no sign; looks-early is grey hatch; fees "what you paid; not a
  what-if"; the headline wraps at the largest text. Merges after #450.
- **#452 (I3) at da328c8: one correction.** The outcomes card now subtracts
  still-held positions from the total, but a still-held position can be
  filed under a buy test (hand-built: bought at 100, 95 the next week, 110
  twenty days on, never sold → `early_entry`, counted in `outcomes` and
  `leaks`). So "None of the tests" came out too small. Sent back: count every
  measured position, say how many are still held, and do not title the card
  as positions that "ended". The first I3 review's points 5 to 7 are still
  in the builder's queue.
- **#449:** every check green; waits for Jimmy to name it.

### Slice I, all four PRs pass review (2026-12-12, 9:32am PST)

- **#452 (I3) at 55977f7: passes.** Outcomes card counts every measured
  position ("None of the tests" 11 = 33 − 22), says how many are still held,
  titled "Which test each position met"; a regression test for a still-held
  position under a buy test. Profile numbers are a headed table; scale labels
  grow. 515 package tests on the review checkout.
- **#453 (I4) at 6b3dcea: passes with one wording change.** Legend drawn
  with the marks, the two Timing notes in one row, part badges scale, the
  unused `.sales` / `.buys` trade filters removed. Driven on the planner's
  simulator (`dd-i4`). Asked: the coverage line says "The other 7" instead
  of "The rest".
- **Merging.** The four are stacked; each head holds the earlier PRs' exact
  commits. They merge in order (#450, #451, #452, #453) as each one's checks
  go green, without merging main in between, after checking that main's tree
  equals the previous head. All four wait on the macOS runners.

### Slice I1, PR #450: merged at 32af23e (2026-12-12, 10:03am PST)

Its first simulator-build run failed on the runner (fsync "Input/output
error" cloning Swift packages, before any code compiled); re-run passed.
main's tree equals 3f5e02a's. Railway deployed 32af23e; `/health` 200;
production's `/openapi.json` carries `episodes`, `episodes_open`,
`exit_gap.by_symbol` and `SetupView.closed`.

### Slice I, the stack would not merge one at a time (10:15am PST)

The planner's mistake: it told the builder not to merge main into the stacked
PRs. After #450 merged GitHub reports all three as conflicting. #451's head
(484f795) never took the I1 review commit 3f5e02a, so it really conflicts
(the I1 test file and openapi.json). #452 and #453 merge cleanly on the
planner's machine, tree equal to each head, but GitHub refuses them
(`project_log.md` is the only auto-merged file).

Changed plan, to spare two trips through the macOS queue: #453's head
b69f430 contains 484f795 (#451) and 55977f7 (#452), all three passed review
at those commits. The builder merges main into #453 only; #453 merges once
as I2 + I3 + I4; #451 and #452 are then closed as landed through #453.

### Slice I: merged (2026-12-12, 10:52am PST)

#453 squashed at `2164f65` on head d0dd953 (main merged in; tree b4d0496f,
the same as the reviewed b69f430). Package tests, the simulator build and the
Postgres check green on that head. main's tree equals the reviewed tree; 515
package tests pass on main on the review checkout; production `/health` 200.
#451 and #452 closed as landed through #453.

| PR | What | State |
|---|---|---|
| #450 | I1: `episodes`, `episodes_open`, `by_symbol`, `SetupView.closed` | Merged `32af23e`, deployed |
| #453 | I2 the ceiling drawn + I3 Timing drawn, "What to change" removed + I4 polish | Merged `2164f65` |
| #451, #452 | I2, I3 | Closed, landed through #453 |
| #449 | Today floor | Open; passed review; needs main merged in; Jimmy names it |

### Today floor, PR #449: refreshed against main at 316e682 (2026-12-12)

main (`2164f65`) merged in, no conflicts; openapi.json unchanged by the
pinned script (+9 lines against main, #449's own fields). The source change
against main is line for line the one reviewed at 6158af6. On the review
checkout: backend 3,644 passed, phone 520 passed. Title now says 0.10% and
"ex-dividend corrects the rating, not the move". GitHub: mergeable; its iOS
and Postgres checks re-running. Merges only when Jimmy names it.

### Today floor, PR #449: merged at 6aac0f0 (2026-12-12, 11:28am PST)

Jimmy: "merge 449". Squashed on 316e682 with the four required checks green;
main's tree equals the reviewed tree. Railway deployed 6aac0f0; `/health`
200. Production, `GET /api/today/moves`, session Dec 11:

| | Move | Normal day | Ratio | Below floor |
|---|---|---|---|---|
| SGOV | +0.050% | 0.022% | none | yes: "Its normal day is under 0.10% of its price…" |
| SHY | +0.135% | 0.207% | 0.65 | no |
| AAPL | −0.814% | 2.079% | −0.39 | no |

Not verified by anyone: `dividend_amount` on production's ex-dividend bars
(no `ex_dividend` on these five rows; none went ex-dividend that session as
far as the stored bars say). The phone shows the change once rebuilt from
main.
