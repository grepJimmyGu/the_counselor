# Work Log — current state

> **This file is STATE, not history.** It answers one question: *where did work
> stop and what happens next?* Read it at boot; **rewrite** the top section at
> every checkpoint rather than appending to it.
>
> **Do not add dated entries here.** Narrative history goes in
> [`project_log.md`](../project_log.md) — the one chronological log. Reflection
> and lessons go in [`docs/BUILDING_LIVERMORE_JOURNAL.md`](../docs/BUILDING_LIVERMORE_JOURNAL.md),
> which is a journal, not a log.
>
> *Restructured 2026-08-13: this file had grown to 1,025 lines and stopped being
> readable at boot — the one thing it was for. Its history moved to
> `project_log.md` under "Earlier sessions"; nothing was lost.*

---

## Current state — 2026-12-11

**`main` is at #447 (`a38b5f2`). The iOS revamp is built, Slice E included.**
All fifteen rows of [`docs/REVAMP_PLAN.md`](../docs/REVAMP_PLAN.md) §6 merged
between 2026-12-05 and 2026-12-06 (#400 to #416), then Slice E (#417 to #427).
The only open PR is #399, which carries the
plan and these records and waits for Jimmy to name it.

**Slice G, "Your trading" on the phone, is built and merged (2026-12-11):**
G1 #436, G2 #437, G3a #438 (backend, deployed), G3b #439
([`docs/REVAMP_PLAN.md`](../docs/REVAMP_PLAN.md) §6, Slice G). A row at the top
of Plans opens one screen: the record for 1M / 6M / 1Y, the broker's own
return figures and account value, worth changing, timing over the whole
record, and what was left out. G3a fixed both broker routes, which read the
wrong fields. The planning session's merge authority for Slice G has ended.
Jimmy first used it signed in on 2026-12-11 at 5:06pm PST: the record took
1.4 to 1.8 s, timing 9.3 s, and his broker refused both of its own figures
(403).

**Slice H, "Your trading" second pass, is built and merged (2026-12-11):**
H1a #440 and H1b #441 (backend, deployed), H2a #442, H2b #443, H4 #444
([`docs/REVAMP_PLAN.md`](../docs/REVAMP_PLAN.md) §6, Slice H). Matching runs
over the broker's whole history, read once an hour; options are their own
instruments; every buy and sale is counted, still open, or left out with one
of ten reasons. The screen leads with the answer, then "What to change" (up
to three items by price, the step as one sentence), then every trade, then
five collapsed details; H4 was a polish pass with the `ui-ux-pro-max` skill.
The planning session's merge authority for Slice H has ended.
**Not verified by anyone:** a real linked account. After Jimmy next opens the
screen signed in, read Railway's log for `snaptrade: activity_shape` (rows per
type, how many carry an option symbol, REI count) and `mirror: timing phases`.
**H3 is built and merged (2026-12-11):** a target and a give-up price on a
stock already held. #445 (`trade_plans.origin`; a holding's prices judged
against the price now) and #446 (positions carry `kind` and `as_of`) are
deployed; #447 is the phone: "N of your M share holdings have no kept trade"
on the Target and Give-up items, the holdings list, and the screen that keeps
the two prices. #448 made three INFO lines reach the production log
(`livermore.snaptrade`, `livermore.trade_history`, `livermore.mirror` only).
main was `a38b5f2` when H closed. Every PR of H is merged; the planning session's authority to
merge ended with them.
**Still to do:** when Jimmy next opens "Your trading" signed in, read
`snaptrade: activity_shape`, `trade_history: read` and `mirror: timing
phases` in Railway's log. Counts the matcher does not handle become a fix.
**Left off on purpose, Jimmy's to decide:** INFO for the rest of the
`livermore` loggers, which include `chat_refusal` (the start of a user's chat
message) and e-mail recipients.
**Open with Jimmy:** whether a reinvested-dividend lot counts as its own
closed trade.
**Slice I is merged (2026-12-12, 10:52am PST):** "Your trading, third pass".
I1 #450 at `32af23e` (backend, deployed, fields live); I2 + I3 + I4 through
#453 at `2164f65`; #451 and #452 closed as landed through #453. 515 package
tests at that commit. The planning session's authority to merge ended
with #453. Not verified: Jimmy's real record, VoiceOver on a device.
**Today floor merged (2026-12-12, 11:28am PST):** #449 at `6aac0f0`, named
by Jimmy ("merge 449"), deployed; production returns SGOV with no ratio and
`range_below_floor`, SHY still rated. `main` is at `6aac0f0`. Not verified:
`dividend_amount` on production's ex-dividend bars.
**Open PRs:** #399 (these docs); a closed-day guard fix is expected from the builder.

**Slice K (research agent): every PR merged by 2026-12-28 12:14am PST (#456 to #465, `main` c99ffa1).** Left: the paper bot's first judgement after Monday's close; the closed-day guard fix for BTCUSD (not Slice K, waits for Jimmy). How it was built: Jimmy appointed
the planner to run it to completion: decide, review and merge Slice K pull
requests, with builders doing the work. Order and slices: `docs/RESEARCH_AGENT_PLAN.md`
§9b-3. Decisions, reviews and merges: `agent-system/SLICE_K_BUILD_WATCH.md`.
Production writes, flags and secrets stay Jimmy's.

**Research agent, how it got here:** paper test run 2026-12-27,
result in `docs/RESEARCH_AGENT_PAPER_TEST.md`. A second test the same night (indicators and a
trading rule, on Nvidia) is in `docs/RESEARCH_AGENT_PAPER_TEST_2.md`; it found
the indicator route is not adjusted for share splits. Jimmy sent that to the
builder as a fix on 2026-12-27 ("交给 builder"); one PR expected, merges only
when he names it. Six production defects were
met on the way (Costco filings 404, a holiday price bar on AAPL and MSFT, a
fiscal-year label, undated valuation figures); listed there. Jimmy sent two
to the builder as fixes on 2026-12-27 ("Send both"): the Costco filings 404
and the holiday price bar. Both merged 2026-12-27 8:12pm PST on Jimmy's word ("merge 454 and 455"): #454
(filings for 52/53-week filers) as dc6838e, #455 (no bar on a closed day) as
9653026, which is `main`. That was two named merges, not standing authority.
Still Jimmy's to run after the deploy: `apps/api/scripts/closed_day_bars.sql`
(the two reads first, then the delete); untested against Postgres. The other four defects
are not assigned. Sweep in #454: 45 of 485 S&P names still have no filings
page (mostly banks, utilities, REITs); not assigned.

**Proposed to Jimmy on 2026-12-11, not answered, nothing written or handed
over:** a website revamp (lighter, readable by AI search, mirroring the
phone), rows W0 to W6, builder "Website: LivermoreAlpha".

**What the iOS app is now:** two tabs and an Account button.

- **Today:** Market today on top (index cards, each opening a trend chart);
  an Ask bar; the user's stocks as tiles sized by how unusual the last
  session's move was; prices the user cares about (saved trades and added
  stocks); where money moved by sector over five weeks; Recently viewed. A new user sees the largest companies.
- **A company page → Consider a trade:** entry, give-up price and target give
  the payoff, odds, duration and momentum, sized from a linked broker's
  account value. "Trade now" hands the order to the user's broker app;
  "Watch" and "I placed it" save the trade. Livermore places no order.
- **Plans:** every saved trade, with "Needs you" on top.
- **Ask:** one question answered only from news and market data the server
  gathered, naming what it used.

**Two things are built and switched off; only Jimmy turns them on:**

| Setting | What it starts | Cost |
|---|---|---|
| `TRADE_MONITOR_ENABLED=true` | Reminders in the app and by email, every 5 minutes in regular hours: entry, give-up, target, and signals turning against a trade | Existing price and email providers |
| `ASK_ENABLED=true` | Ask answers | One language-model call per question; read `LLM_MODEL` first |

**Nobody has checked** (no session has an account): a signed-in save in
production, a real linked-account value, a reminder with the monitor on, a
real Ask answer, the photo picker for the screenshot import, a live market
session.

The full record (what was decided by default, the issues collected, what only
Jimmy can do) is [`REVAMP_BUILD_WATCH.md`](REVAMP_BUILD_WATCH.md), "Delivery".

### Next

- **Slice E, Today's second pass, is built and merged (2026-12-06).** Rows E1
  to E4 of [`docs/REVAMP_PLAN.md`](../docs/REVAMP_PLAN.md) §6: #417, #418,
  #420, #421, #423, #424, #425, #427 and #426; `main` is at `30cc8cf`. Today
  now opens with Market today (short index cards the user chooses by search;
  33 entries, four on by default); a card opens a trend chart, 1D to 10Y,
  where a date can be read and a range selected and zoomed; the Watchlist
  section is gone and its stocks live in "Prices you care about"; both
  sections have Add. The planning session merged these at Jimmy's word
  (Slice E only; that authority ends here) and ran the index-history backfill
  (14 symbols, 54,608 rows).
- **Checked after the last merge (2026-12-06, production, read-only):** all 33
  entries and 9 ranges answer; 229 range changes and 77,964 ten-year points
  agree with an outside source; all 33 cards equal the outside close and day
  move. Every Today and panel request answers in under 0.8 s; a company page
  opened before answers in under 1 s, and one nobody opened that week took
  6.2 s (the known rebuild in the request path, not part of this slice). The
  table is in `REVAMP_BUILD_WATCH.md`, "Slice E, delivery".
- **Switched off, waiting on Jimmy:** the top 3 and bottom 3 stocks. Neither
  quote provider serves more than one quote per call on our plans, so ranking
  522 stocks live costs 522 calls per refresh. The panel says "Livermore isn't
  ranking this index's stocks yet." until he chooses: a daily price job with
  the ranking as of the last close (recommended; it is issue 33), a paid plan
  with bulk quotes, or paced single calls. Do not hammer
  `/api/today/markets/sp500/movers` in production.
- **Not yet seen:** the daily refresh's first real run (Monday 2026-12-07,
  5:40pm New York); the panel during a live session; anything signed in.
- **Slice F, the polish pass on the iOS app, is built and merged
  (2026-12-06):** #428 to #434, `main` at `018b9d4`. Readable contrast,
  44-point tap areas, large text sizes, Reduce Motion, the look Jimmy chose
  ("Ledger"), and three truth fixes (a rounded zero, the Today tiles, a stale
  sector row's date, R45). Structure, numbers and requests unchanged. The
  record is `REVAMP_BUILD_WATCH.md`, "Slice F, delivery"; the audit is
  `docs/ios-polish/F0_AUDIT.md`. The planning session merged these at Jimmy's
  word ("You merge them"); that authority ended with #434. **Not done:** a
  live VoiceOver pass on Today and the panel (the builder's desktop-access
  prompt was never answered).
- **Sentiment zero-score fix, merged and deployed (2026-12-06, #435):** a
  score stored as 0 is now read back from the cache as 0, not as its default.
  Jimmy named it ("Yes, fix the zero-score bug and you merge it"); the
  planning session merged that PR only. Proof is the regression test; no
  cached summary existed to read at deploy time.
- **Jimmy tries it on his phone**, then decides the two switches.
- **The website** follows only after he has seen the iOS version, with its own
  plan. It still has strategies, positions, templates and exits; the app no
  longer does.
- **Follow-ups waiting for his word**, none started: delete the unlinked
  screens (Strategies, Agent, Actions, the order tickets); a daily price
  refresh over the whole large-company list; cleaning 33 dead tickers out of
  that list; rate limits on the public routes; trending on Reddit and X
  (parked until a data source is chosen); push notifications (waits for the
  Apple Developer account).
### Waiting on Jimmy (collected 2026-12-06, at his request, to finish later)

None of these blocks Slice E.

From the finished build:

1. Try the app signed in on his phone. Only there: the first saved trade
   (which proves `trade_plans` exists in production), a real account value, a
   reminder, a real Ask answer, the photo picker.
2. Reminders: `TRADE_MONITOR_ENABLED=true` on Railway, then redeploy.
3. Ask: `ASK_ENABLED=true` when he wants it on. `LLM_MODEL` on Railway is
   gpt-4o-mini (read 2026-12-06), so about $0.0004 an answer and $1.60 on the
   worst possible day.
4. Name PR #399 (the plan and these records).
5. Two wording fixes on Ask, his word needed before the builder touches them:
   the privacy line does not say the server keeps each question and answer;
   the sample NVDA answer says 2.3× a normal day while the sample tile says
   0.8×.
6. Say when the builder may tidy its worktree
   (`/Users/jimmygu/the_counselor-options`) and scratch folder.
7. Decide, none started: delete the unlinked screens; a daily price refresh
   over the large-company list (issue 33); remove 33 dead tickers (issue 32);
   rate limits on public routes (issue 30); the website revamp.

For Slice E:

8. (Settled 2026-12-06: the planning session merges the Slice E PRs.)
9. (Done 2026-12-06: he signed the Railway tool in; the planning session
   runs the index-history backfill.)
10. Only if he wants real industry index numbers rather than their funds:
    choose a paid data source.
10b. Top and bottom stocks exist for the S&P 500 card only (asked
    2026-12-06). For the Dow, the Nasdaq-100 fund, the Russell 2000 and the
    industry funds he chooses a source for member lists: the fund issuers'
    published holdings (free) or a paid provider plan (the provider's lists
    return 402 today).

Older, still on record in `docs/PROJECT_BACKLOG.md` §2 (not rechecked on
2026-12-06):

11. `RESEND_API_KEY` and the sending domain: password-reset emails do not go
    out without it.
12. `GOOGLE_IOS_CLIENT_ID` on Railway (and confirm `GOOGLE_CLIENT_ID`): Google
    sign-in in the iOS app.
13. An Apple Developer account: push notifications and iPhone-suggested
    passwords.

- **Roles:** the planning session reviewed and merged the build at Jimmy's
  instruction of 2026-12-05. That covered the revamp rows only and ends with
  them; any new PR merges only when Jimmy names it.

---

## Quant Engine track — as left on 2026-09-10

*Unchanged by the 2026-11-20 checkpoint. The planning session owns this block.*

**Eleven PRs merged**, #355 → #365.

> 📍 **Read [`docs/QUANT_ENGINE_MAP.md`](../docs/QUANT_ENGINE_MAP.md) before
> planning any 43-series work.** It maps the blueprint's §1–§40 to what ships
> and carries the ranked open questions. This file says where work *stopped*;
> the map says what the work is *for*.
>
> ⚠ Two sessions ran in parallel on 2026-09-09 and collided twice (#362
> duplicated a fix already written elsewhere; #365 rewrote the file #362 had
> just repaired). Both were in separate worktrees the whole time — worktrees
> did not prevent it. Sessions now split by **role**; see CLAUDE.md
> "Session roles".

The Quant Engine packet went from "43a shipped, both lenses blocked" to
**level 0, 1 and 2 of the maturity ladder live end to end**: the Mirror
measures your record, the Timing Engine measures your entries and exits
against it, and a finding can now be saved as a rule that outlives the tab.

| PR | What it did |
|---|---|
| [#355](https://github.com/grepJimmyGu/the_counselor/pull/355) | 43a §3.8 — `TradeEpisode` + `PortfolioSnapshot`, the reconstruction both lenses read. Unblocked 43b and 43c |
| [#356](https://github.com/grepJimmyGu/the_counselor/pull/356) | 43b P0 — markouts, excursions, catalog snapshot, the two classifications, `GET /api/mirror/timing` |
| [#357](https://github.com/grepJimmyGu/the_counselor/pull/357) | Mirror v2 four zones + the WHEN section rendering 43b's numbers |
| [#359](https://github.com/grepJimmyGu/the_counselor/pull/359) | 43e Rules P0 — `Rule` object, `/api/rules`, `/account/rules`, and Save-as-a-rule on the WHEN section |
| [#360](https://github.com/grepJimmyGu/the_counselor/pull/360) | Session handoff docs |
| [#361](https://github.com/grepJimmyGu/the_counselor/pull/361) | The exit plan — `POST /api/mirror/exit-plan`, `LeakTrade` evidence rows, the exit-gap net split, `SnapTradeReadFailed` |
| [#362](https://github.com/grepJimmyGu/the_counselor/pull/362) | `/account/brokerage` died on load — `LeakView` computed `trades` and never serialised them. `ExitGapView` had the same hole |
| [#363](https://github.com/grepJimmyGu/the_counselor/pull/363) | Two ways into Quant Rules from Home — **closes the "no entry from Home" gap** |
| [#364](https://github.com/grepJimmyGu/the_counselor/pull/364) | The Mirror was gated on a value that means something else |
| [#365](https://github.com/grepJimmyGu/the_counselor/pull/365) | The portfolio step fits one screen; overlay shortlist |

### Next, in order

1. **43c P0 — Allocation Lens.** Unblocked since #355. Slots into the
   HOW MUCH section of the frame #357 built. ~1.5 wk.
2. **43b P0's trade page** — the per-episode drill-down (chart with entry/exit
   markers plus that episode's numbers). The last open item on P0's DoD; the
   aggregate view shipped without it, deliberately.
3. **43d**, before 43b P1 rather than after.

⚠ **Items 1 and 2 are contested.** #361 ships an exit plan whose rule saves at
`saved` with no path to `tested`, because the blueprint's §22 validation
methodology does not exist. The larger question: *is rule discovery
statistically possible on a 33-episode record at all?* See the map's "fork
worth deciding first" — do not start 43b P1 without settling it.
4. **43b P1**, then **43c P1** (43c P1 never waits on 43d).
5. **43e Playbooks** — needs 43d for the `validated` state.

Jimmy owns three: the 43f blueprint (unblocked now that 43b P0 exists), the
free/paid tier boundary, and Stripe.

### ⚠ Stripe is the decision that compounds

43b shipped **ungated** on 2026-08-28 — correct, since a tier gate today
enforces against a paywall nobody can pass (four price IDs and the
secret/webhook keys sit on Railway in test mode). But 43c, 43d and the paid
half of 43e all queue behind the same question, and every surface shipped
ungated is one somebody has to gate retroactively.

### Coverage gap worth knowing before reading any 43b output

`price_bars` holds **no ETFs or ADRs**. On the live account that cost 24 of 57
episodes — UVXY alone carried 15 — so the WHEN section measured 58% of that
record and omitted its most-traded symbol. The engine names every exclusion
and the surface states the measured share, so this is coverage rather than
correctness. Deferred by Jimmy; see `docs/PROJECT_BACKLOG.md` §5.

### Three defects the live runs caught that fixtures did not

Worth repeating because the pattern held all session: **this packet's failure
mode is not a broken page, it is a plausible number.**

- **§3.8 same-day netting.** BHP and UVXY netted to exactly zero units against
  a broker holding zero and were still excluded — a same-day buy and sell were
  judged in feed order. Day deltas are now netted per symbol first.
- **Giveback priced on the wrong units.** It used the episode's total units,
  assuming the whole position was on at the high. Priced on units actually
  held at the MFE date it fell $10,535 → $4,349, collapsing its lead over
  `panic_exit` from 3.2× to 1.3×. A slightly different record would have named
  the wrong thing as the user's biggest problem.
- **A mock that had drifted from its contract.**
  `strategy-dashboard-page.test.tsx` mocked two endpoints as `[]` when both
  return objects, throwing during render about one run in five. I "fixed" it
  first by hardening the components, re-sampled, and it still failed — which
  is what sent me to the mock. `vi.mock` is untyped, so it drifted: the same
  schema-drift class the types-first rule exists to catch, one layer down.

### Don't touch without coordinating

Nothing on this track is in flight. All branches through #365 are landed.

Lane split as of 2026-09-10: the **planning session** owns `docs/`,
`agent-system/` and the roadmap; **executing sessions** own `apps/`. See
CLAUDE.md "Session roles".


---

## Stage Execution Queue

| Stage | Status | What landed |
|---|---|---|
| Stage 1 | ✅ SHIPPED 2026-05-18 | Real accounts + tier entitlements + monthly meter + `Plan` |
| Stage 1a | ✅ SHIPPED 2026-05-20 | `WeeklyUsage` + `AnonymousSession` + `SavedStrategy` + anonymous flow + `QuotaBadge` |
| Stage 2 | ✅ SHIPPED 2026-05-19 | Stripe billing (4 tiers, 14-day trial, Checkout + Portal, webhook + idempotency, APScheduler) |
| Stage 3 | ✅ SHIPPED 2026-05-20 | `require_entitlement` + `GATING_ENABLED` (shadow) + runs/universe/history caps + robustness whitelist + S&P 500 scope + UpgradeModal/SoftPaywall/402 interceptor |
| Stage 4a | ✅ SHIPPED 2026-05-20 | `published_strategies` + `attribution_visits` + `/s/[slug]` + ShareButton + Scout auto-publish |
| Stage 4b | ✅ SHIPPED 2026-05-20 | `/community` feed + Clone-to-workspace |
| Stage 5a | ✅ SHIPPED 2026-05-20 | `stripe_invoices` + creators tables + `revshare_service` + sitemap/robots + StructuredData + 3 SEO sample pages |
| Stage 6a | ✅ SHIPPED 2026-05-20 | PostHog + Resend safe-no-op wrappers + 10 events + EmailPreference + welcome email + `/account/email` + H1 A/B flag stub |
| **Stage 5b** | **Deferred — traffic-gated** | 47 more SEO landing pages (editorial), comparison pages (legal), creator UI, payout/gate crons |
| **Stage 6b** | **Deferred — traffic-gated** | 7 more email templates, ZH copy, 4 cron jobs, Resend webhook, PostHog dashboards |

> **Note:** PRDs 11/12/13/14 below were exploratory drafts (May 11-12). All four got rewritten properly as Stages 1-4. Do not reopen the PRD branch model — Stage 1-6 is canonical.

---

## Open To-Dos (non-Stage)

| # | Item | Priority | Trigger |
|---|---|---|---|
| 1 | Set `EMAIL_UNSUB_SIGNING_KEY` on Railway | High | Before first real email send (currently unsafe dev default) |
| 2 | Set `CAN_SPAM_ADDRESS` on Railway | High | Before scale-marketing (≥100 users) |
| 3 | Move uncommitted `research-workspace.tsx` to feature branch | High | Git workflow rule — never edit on `main` |
| 4 | Reddit API credentials | Medium | When approved → add `REDDIT_CLIENT_ID` + `REDDIT_CLIENT_SECRET` |
| 5 | Frontend lint debt (92 errors on 2026-11-20; it was 26) | Medium | Clear it, then add lint to `web-ci.yml`; until then lint is not a CI gate |
| 6 | PRD-05: `not_supported` strategy handling | Low | Redirect UX — needs design decision |
| 7 | Market snapshot staleness bug | Low | `fix/market-snapshot-staleness` branch |
| 8 | Sentiment pre-warmer background job | Low | Top-100 S&P 500 every 3h via APScheduler |

See [docs/DEFERRED.md](../docs/DEFERRED.md) for the ~30 trigger-gated items split across Stage 5b + Stage 6b.

---

---

## Rollback Reference

```bash
# Railway: Deployments tab → previous deploy → Redeploy
# Vercel:  Deployments → previous deploy → Instant Rollback
# Code:    git revert <the squash commit of the PR> on a branch, then a PR
```

The `prd-NN-complete` tags stop at `prd-14-complete` (May 2026) and are not a
usable rollback point for anything since.

---

---

## Resumption Checklist

For any Claude session (new or returning) picking up Livermore, follow this
exact sequence. It takes ~3 minutes and bootstraps the full project state.

```bash
# 1. From the canonical root, see what shipped recently and what's open
cd /Users/jimmygu/the_counselor
git fetch origin && git log --oneline -15 origin/main   # last 15 PRs to land (local main may be stale)
gh pr list --state open                # in-flight work from sibling sessions
git worktree list                      # other sessions' active worktrees
```

```bash
# 2. Read these four files in order — they're the canonical sources
#    The root CLAUDE.md auto-loads via Claude Code; the others must be read explicitly.
cat agent-system/WORK_LOG.md           # ← THIS file: current state + next action (read first)
head -120 project_log.md               # latest day's shipped work (chronological)
cat docs/PROJECT_BACKLOG.md            # every open item with trigger conditions
cat apps/api/CLAUDE.md                 # the backend traps (auto-loads when editing apps/api/)
```

```bash
# 3. (Optional) Episodic context for why decisions were made the way they were
sed -n '/^### Episode 2[5-9]/,/^### Episode/p' docs/BUILDING_LIVERMORE_JOURNAL.md
# Each episode is story-shaped — useful when you need WHY, not just WHAT.
```

```bash
# 4. Before touching code, verify production is healthy
curl -s https://thecounselor-production.up.railway.app/health
# If the task involves Market Pulse, run the audit skill before changing anything:
#   /market-pulse-audit
# It surfaces drift and confirms 11 OK · 0 WARN · 0 ERROR baseline.
```

**Pickup prompt for a fresh Claude session (copy/paste-ready):**

> *Pick up Livermore. Read `agent-system/WORK_LOG.md` first for current
> state + next action, then `docs/PROJECT_BACKLOG.md` for open items,
> then `project_log.md`'s most recent entry for what shipped today. Run
> `git log --oneline -15` and `gh pr list --state open` to see live PRs.
> If the task touches Market Pulse / Top Movers / Sector Rotation, run
> `/market-pulse-audit` before changing anything.*

**Pre-existing hard rules** (from CLAUDE.md, restated for emphasis):

- Work in a `git worktree` cut from `origin/main`, not in the canonical root
- Merge a PR only when Jimmy names it; otherwise open the PR and stop
- Branch prefix `<agent>/<type>/<slug>` (e.g. `claude/feat/<slug>`)
- Backend tests pass + frontend build clean before any PR opens for merge
- Disambiguate suspect hashes with `git cat-file -t <hash>` before treating as a git SHA — the Railway-deploy-ID confusion cost 16 hours on 2026-05-26
