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

## Who is building what

| Row | Session | State |
|---|---|---|
| A1 Price tab signals | Started by "Revamp A1" in `/Users/jimmygu/the_counselor-a1`, branch `claude/feat/ios-price-horizon-signals`; to be handed to "IOS: Livermore" | In progress, uncommitted (2026-12-05) |
| A2 Account value (backend) | Nobody. A session card is proposed and not started | Not started. A3 needs it |
| A3 onward | "IOS: Livermore" | Waiting on A1 |

## Sign-offs

None yet.

## Issues collected (not blocking)

| # | Row | Issue | Raised |
|---|---|---|---|
| 1 | A1 | The "Method and source" button on the Key levels card is 36 × 28 points; the app's other controls and the prototype use 44. Small touch target | 2026-12-05, from the work in progress |

## Stops

None.
