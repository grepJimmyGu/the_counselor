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
| A1 Price tab signals | "Revamp A1" | PR #400 open; reviewed; waiting on its last CI check |
| A2 Account value (backend), then the other backend rows | "Revamp A1" | Told to start A2 after A1, plan to the reviewer first |
| A3, A3b, A4, B4, C2, C3, D2 (iOS) | "IOS: Livermore" | A3 plan checked and given the go-ahead; starts from main once A1 is merged |

## Sign-offs

| Date | What | Outcome |
|---|---|---|
| 2026-12-05 | A3 plan from IOS: Livermore | Go-ahead, with five corrections: no dead slider when no broker is linked; no dead-end (new row A3b adds "Trade now"); R20 checked with the bottom bar's height reserved; the entry-at-price-now prefill and the 60-day limit kept as single constants; three additions to the Odds card (entry reached on X of N days, the dates tried, how an entry above the price fills) |
| 2026-12-05 | PR #400, A1 | Reviewed, on plan. Diff read in full for the logic; eight files, all in the Price tab's scope. The two new signals match the hand calculation in the PR (NVDA: -11.5%, -7.6%) and the same numbers were seen in the app on an iPhone 17e simulator against production: both horizons, a signal opened to its arithmetic and chart, and a method sheet. iOS tests and the simulator build pass in CI |

## Issues collected (not blocking)

| # | Row | Issue | Raised |
|---|---|---|---|
| 1 | A1 | The "Method and source" button on the Key levels card is 36 × 28 points; the app's other controls and the prototype use 44. Small touch target | 2026-12-05, from the work in progress |
| 2 | A1 | On a signal card, when the value is at the end of its scale the marker sits off the left end of the track, and the track starts at a different place on each card because the value's width varies | 2026-12-05, seen in the simulator |
| 3 | A1 | Not seen by anyone: dark mode, VoiceOver, a stock with under 200 days of history (tests only), and a live market session. The PR says so | 2026-12-05 |
| 4 | Backend | Found by the A1 builder: `/api/data/daily/{symbol}` returns different `adjusted_close` values for the same days depending on the `start` asked for. The app always asks for six years, so it agrees with itself. Outside the revamp; belongs with the price-basis work | 2026-12-05 |

## Stops

None.
