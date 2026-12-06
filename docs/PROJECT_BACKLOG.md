# Project Backlog

The single place to look for everything that's outstanding on Livermore but
not actively being worked on. Living document — add, update, prune.

**Not a duplicate of:**
- [`docs/DEFERRED.md`](DEFERRED.md) — items cut from each stage spec, gated
  on traffic events. Cross-linked below; don't restate the list here.
- [`docs/KNOWN_ISSUES.md`](KNOWN_ISSUES.md) — post-mortems for shipped
  bugs. Items in this backlog should link there when relevant.
- GitHub issues — the canonical task tracker for actionable items. This
  doc points to the issue; the issue holds the conversation + spec.

**Last refreshed:** 2026-05-22 (post Phase 1c–1f ship)

---

## 1. Schema drift triage (10 items)

Surfaced by `apps/api/scripts/check_schema_drift.py` on 2026-05-21 (first
run, against prod via Railway). Each line is either a real drift (WARN)
or a benign artifact (DIFF/INFO). One issue per WARN; no issues for
DIFF/INFO unless they later cause real friction.

**Triage discipline:** one drift = one decision = one deploy. Do not
bundle into a sweep migration; each item carries its own risk profile
and wants isolated blame on rollback. See the rationale at the bottom of
this file under "Discipline notes."

### Real triage queue — 9 WARN items

| # | Drift | Triage | Backfill question | Issue |
|---|---|---|---|---|
| 1 | `backtests.is_public` nullable=YES prod, NO model | Fix | NULL → `false` (privacy-safe default) | [#TBD] |
| 2 | `users.email` varchar(255) prod, varchar(320) model | Fix | none — pure widening | [#TBD] |
| 3 | `users.last_login_at` tz-naive prod, tz-aware model | Fix carefully | `AT TIME ZONE 'UTC'` (Railway runs UTC) | [#TBD] |
| 4 | `users.email_verified_at` tz-naive prod, tz-aware model | Fix carefully | same as #3 | [#TBD] |
| 5 | `users.created_at` nullable=YES prod, NO model | Fix | `COALESCE(created_at, NOW() - INTERVAL '1 year')` OR derive from related row | [#TBD] |
| 6 | `users.updated_at` nullable=YES prod, NO model | Fix | same as #5 | [#TBD] |
| 7 | `users.locale` nullable=YES prod, NO model | Fix | NULL → `'en'` (Stage 1 default) | [#TBD] |
| 8 | `users.oauth_provider` varchar(20) prod, varchar(32) model | Update model | shrink `String(32)` → `String(20)`; no DB touch | [#TBD] |
| 9 | `users.oauth_subject` varchar(100) prod, varchar(255) model | Update model | shrink `String(255)` → `String(100)`; no DB touch | [#TBD] |

### Accept / defer — 1 INFO item

| # | Drift | Disposition |
|---|---|---|
| 10 | `robustness_jobs.user_id` exists in prod, not in model | Accept. Zombie column from PRD-04 era. Schedule a `ALTER TABLE DROP COLUMN` cleanup at next convenience; not urgent (column is unused; no FATAL behavior). |

### Noise (17 DIFF items)

All 17 are `model=float prod=double precision` — `SQLAlchemy Float` always
compiles to `FLOAT`, Postgres always stores as `double precision`. Numerically
equivalent, pure noise. Suppressed from exit code by design.

### Tripwire baseline

After all 9 WARN items resolve, the baseline becomes **17 DIFF + 1 INFO**.
Any future WARN line is a new bug; the daily `check_schema_drift_job`
already logs `INVARIANT_BROKEN: schema_drift WARN ...` so growth past
this baseline is visible without further infrastructure.

---

## 2. Pre-launch operational tasks

Things that must be done before specific real-world events (first email
send, first real customer, scaling marketing past ~100 users). None are
actively blocking development; all are gates on going-live activities.

| Item | Trigger | Where it lives | Effort |
|---|---|---|---|
| Set `EMAIL_UNSUB_SIGNING_KEY` on Railway | Before first real email send | `openssl rand -hex 32` → Railway env var | 1 min |
| Set `CAN_SPAM_ADDRESS` on Railway | Before the daily signal-alert cron first fires with any active subscriber (signal-alert email body interpolates this string — sharper trigger than the original "scaling past ~100 marketing users") | Railway env var, plain text address | 1 min |
| Ship Stage 8 v0 Phase C — `/account/saved/[id]` route | Before `SIGNAL_ALERTS_ENABLED=true` lets the cron actually dispatch an email. The all-scope unsub message in `apps/api/app/api/routes/email.py:184` tells users to "Re-enable per-strategy from /account/saved" — that route is Phase C work. Ship Phase C before the first signal email goes out or the link 404s. | Phase C frontend (`SignalPanel`, `SignalIntroModal`) | ~4-6h |
| `POSTHOG_API_KEY` + `NEXT_PUBLIC_POSTHOG_KEY` | When ready to collect analytics | Railway (backend) + Vercel (frontend) | 5 min |
| `RESEND_API_KEY` | **Before password reset can work.** `POST /api/auth/password/reset/request` emails a 6-digit code and nothing else delivers it; without the key the request is accepted, no email goes out, and the backend logs `password reset code NOT emailed`. Also needs livermorealpha.com verified as a sending domain in Resend (the code is sent from `team@livermorealpha.com`). Was: "when ready to send welcome email" | Railway env var | 1 min + DNS records |
| Set `GOOGLE_IOS_CLIENT_ID` on Railway | Before the iOS app's Google sign-in can work. The app's ID tokens carry the iOS OAuth client's ID as their audience, and the backend refuses any audience it has not been given. Create the client in Google Cloud (Credentials → OAuth client ID → iOS, bundle ID `com.livermorealpha.app`) and put the same value in `APIEnvironment.googleClientID` in the app | Railway env var | 5 min |
| Confirm `GOOGLE_CLIENT_ID` is set on Railway | Now (one-off). The website signs in through NextAuth, so the backend may never have needed it. `POST /api/auth/oauth/google/callback` used to skip the audience check when it was empty; it now refuses every token until at least one client ID is set | Railway env var; same value as Vercel's `GOOGLE_CLIENT_ID` | 1 min |
| Confirm `LLM_PROVIDER` / `LLM_API_KEY` / `LLM_MODEL` on Railway | Before the portfolio agent's conversation can work in the iOS app. `GET /api/agent/profile` returns `chat_available: false` without them; the agent's checks and findings do not need a model | Railway env vars (the same ones the website's chat uses) | 2 min |
| Run `apps/api/scripts/backfill_today_markets.py` (revamp E1) | After E1 merges. Dry run first (default): per symbol, provider rows and dates, stored rows, rows to insert, and quality checks (exit 1 on a failure; `--write` skips a failing symbol). Then `--symbols X --write` one at a time, insert-only. Loads ^GSPC/^DJI/^IXIC/^RUT/^VIX index levels (11 years, FMP) and SOXQ, KBE, KRE, XBI, XOP, IGV, EFA, MDY, EEM (Alpha Vantage). Up to ~50k rows: check the Postgres disk first (apps/api/CLAUDE.md trap 10). Until it runs, four of the five index cards offer 1D/1W only and ^GSPC stops at 3Y (R30). Then merge E1b, the daily refresh that keeps them current | The planning session (Jimmy handed it the backfill on 2026-12-06), with `DATABASE_URL`, FMP and AV keys | 10 min |
| Turn on Ask: `ASK_ENABLED=true` (default off) | When Jimmy has seen Ask's cost (PR for revamp D1). While off, `POST /api/ask` answers "Ask isn't switched on yet." and calls no model, fetches nothing, writes nothing. Optional, same deploy: `ASK_MODEL` (empty = `LLM_MODEL`; any cheaper model the `LLM_BASE_URL` host serves), `ASK_DAILY_CAP` (20 per user per 24 h), `ASK_GLOBAL_DAILY_CAP` (2,000 a day, all users), `ASK_MAX_OUTPUT_TOKENS` (600), `ASK_TIMEOUT_SECONDS` (30), `ASK_MAX_CONCURRENT` (20). Afterwards read the `ask_timing` and `ask_check` log lines for real token counts, times and rejections | Railway env vars | 1 min |
| `AGENT_MONITOR_ENABLED` (default on) | Only if the agent's scheduled scans need stopping: set `false`. Users can still ask it to check | Railway env var | 1 min |
| `AGENT_SCAN_CONCURRENCY` (default 8), `AGENT_CHAT_MAX_CONCURRENT` (default 40) | Only to tune the agent under load. Scans at once across the scheduled job and "Check now" (the job uses two fewer); agent conversations streaming at once, past which a new one gets a 503 "busy". Raising the first raises the connections and broker calls the agent can make at once | Railway env var | 1 min |
| `DB_POOL_SIZE` (default 10), `DB_MAX_OVERFLOW` (default 20) | Only if Postgres reports too many connections, or requests log `QueuePool limit ... reached`. The total must stay under Postgres's `max_connections` (100 by default) with room for two containers during a deploy | Railway env var | 1 min |
| Find SnapTrade's rate limit for this account | Before the agent has more than a few hundred users with a brokerage linked. Each scan of a linked user is 1 + (accounts) SnapTrade calls, six users at a time; nothing paces that today | SnapTrade dashboard or support | 15 min |
| Move the in-memory caches to Redis | Before running more than one server process. The company page, live quotes, filings and the agent's limits all live in the one process's memory; a second process would not share them, and the scheduler's jobs would run twice | Decision + engineering | 1–2 days |
| Verify `GATING_ENABLED=true` was intentional | Now (one-off) | Railway env var; confirmed 2026-05-21 ✓ | done |
| Set `SCREENER_SNAPSHOT_ENABLED=true` on Railway | When PRD-23b ships the screener UI (or to run the real live-data S&P demo). The 23:00 UTC `signal_snapshot_warm` cron is registered but no-ops until this is set, so it adds zero load pre-launch. First enable warms ~52 primitives × 525 S&P symbols ≈ 27k rows daily from cached bars. | Railway env var (PRD-23a slice 2b) | 1 min |
| Set `LIVE_QUOTE_TTL_SECONDS` (and optionally `LIVE_QUOTE_PROVIDER=alpha_vantage`, `ALPHA_VANTAGE_QUOTE_ENTITLEMENT=realtime`) on Railway | When prices on `/api/live/quotes` should be fresher than 30 s — the iOS app polls every 10 s and is capped by this cache. **Before** setting the provider: confirm the Alpha Vantage plan includes "Realtime US Market Data" *and* that it is licensed for serving prices to users (AV's own response says commercial use is by arrangement with support@alphavantage.co). An un-entitled key is safe — AV answers with sample data, which is discarded, and quotes fall back to FMP — but it buys nothing. After enabling, check Railway logs for `alpha_vantage_quotes: asked for N symbol(s), got M quote(s)`: an entitled response has never been observed, so the first production cycle is the test of the parser | Railway env vars; all default to today's behaviour (`fmp`, `30`) | 5 min + the licence conversation |

---

## 3. Git / branch hygiene

Cleaned on 2026-11-20: 44 remote branches, 135 local branches and 14 worktrees
whose PRs had merged were removed, and GitHub now deletes a branch when its PR
merges. What is left needs a decision, not a sweep:

| Item | Why it's here | Disposition |
|---|---|---|
| **The canonical root is stale** (`/Users/jimmygu/the_counselor`) | Its `main` was 17 PRs behind `origin/main`, its files older than that, with about 200 entries in `git status` (26 untracked). Sessions still land there and link its `node_modules` | Jimmy: look at the untracked files, then reset it to `origin/main` and reinstall. Nothing was touched |
| 8 remote branches whose PRs were closed without merging (#41, #247, #292, #308, #335, #345, #358, #374) | Each may hold work that never landed. #374 is superseded by #380 | Jimmy: delete, or say which to revive |
| 5 worktrees left on purpose | `leaktrades` and `render` (merged PRs, but uncommitted files), `mark-executed` and `bl2` (closed PRs), `livequotes` (superseded by #380) | Check the uncommitted files, then remove |
| 6 local branches whose tip differs from their merged PR (#131, #161, #190, #215, #221, #223) | Something was committed after the PR's head | Compare with `main` before deleting |
| `codex/improve-chat-builder` branch (local worktree) | Codex agent's parallel chat-builder work from May 19-20 (Episode 17), never merged | Decide: merge, rebase + merge, or close. Likely superseded by [build_specs/research_chat_v2.md](../build_specs/research_chat_v2.md) — review before discarding. |

---

## 4. Open product decisions

| Decision | Context | Status |
|---|---|---|
| Chat v2 (Research Partner) | [`build_specs/research_chat_v2.md`](../build_specs/research_chat_v2.md), 660 lines, Year-1 proposal | Awaiting go/no-go. Phasing in §6 — 3 phases × ~4 weeks. Untracked file; will need to be committed before Phase 1 starts. |
| PRD-05 `not_supported` strategy handling | Strategy parser returns `not_supported` when LLM can't map the request to a backend strategy type. UX redirect TBD. | Low priority, in discussion. No Stage equivalent yet. |
| Drop `robustness_jobs.user_id` zombie column | Schema drift item #10 above | Schedule when convenient; not urgent. |
| Live commodity spot prices on `/commodities/[symbol]` | Page displays $/oz, $/bbl (commodity spot units). FMP `useLiveQuotes` returns ETF share prices (GLD, USO, COPX, WEAT) — different scale. Overriding `spotPrice` with the ETF quote re-introduces the WTI $133 vs $83 bug fixed earlier. Deferred 2026-05-21 after the live-quote rollout. | Skip until a live commodity-spot data source exists (Alpha Vantage commodity API, FMP futures plan, or a backend conversion factor). Option B from the rollout — supplementary "ETF proxy: $X ▲%" chip alongside the spot — is still available if visual freshness becomes more important than data fidelity. |
| ~~Signals v0 Phase B (daily cron + email alerts + signal-unsub) — paused for reshape~~ | ✅ **Reshaped and shipped as PRD-19 Phase B on 2026-06-08/09** in 5 sequential PRs (#150 Mark-as-Executed → #152 dispatcher wiring → #153 prefs + UTC fix → #154 daily digest → #155 unsub webhook). End-to-end backend retention loop in place: cron flips signal → SignalEvent + dispatch → user clicks Mark-as-Executed → PostHog `notification_dispatched` joins against `notification_executed` on `signal_event_id` for latency_seconds. Three latent bugs from the original PR #88 caught pre-merge: wrong `send_email` signature in dispatcher, literal `{{unsubscribe_url}}` tokens in email body, in-memory throttle counters resetting across cron ticks. Plus drive-by trap #16 fix in signal_cron. | Done. See WORK_LOG.md "Current Session" + Episode 35 in BUILDING_LIVERMORE_JOURNAL.md. Frontend (Steps 5+6) remains — tracked separately below. |
| ~~**PRD-19 Phase B frontend (Steps 5+6)** — NotificationBanner + MarkAsExecutedButton + NotInvestmentAdviceFooter bricks; NotificationSettingsForm + `/account/notifications` page~~ | ✅ **Shipped 2026-06-09 in PR #157** as a single bundle (Step 5's banner deep-links to Step 6's settings page, so a 2-PR stack would need typed-route casts only to remove them in the follow-up). 4 new bricks + the page; 24 new component tests; 99 frontend tests total, build clean. Architectural note: inlining `<MarkAsExecutedButton />` on each banner row (instead of on `/strategies/[slug]`) avoids the legacy-`BacktestRecord` vs new-`SavedStrategy` ID-surface mismatch. | Done. Remaining operational follow-ups in WORK_LOG.md "Next session" block: PostHog dashboard, email-client QA, `CAN_SPAM_ADDRESS` + `EMAIL_UNSUB_SIGNING_KEY` env vars on Railway. |

| **Blocks 5+6 — catalysts + themes (home, below the fold)** | Last of Jimmy's six-block spec, merged into one 今天炒什麼-style block (theme + the news reason — a theme with no "why" is thin, a catalyst with no theme is noise). `news_catalyst` and `catalyst_materiality_score` already exist in `sentiment_signal_summaries`; the gap is that **nothing populates them in bulk** (computed on-demand per symbol), plus there is no market-wide read endpoint — every sentiment route is `/{symbol}/...`. | **BLOCKED on the Alpha Vantage tier.** Costs 1 AV news call + 1 LLM call per symbol (LLM skipped under 3 articles). On the free tier (25 req/day) the nightly job cannot exist at any useful size; on premium it is trivial. Design is sized to ~60–80 symbols (today's movers + theme constituents), NOT the R3000 — "what's firing today" is about notable names. **NOT the same thing as the `Catalysts` block on Home** (shipped #319, 2026-08-13) — that one surfaces the five `kind: "sentiment"` starting points over the news ticker and needs no per-symbol AV/LLM work. This row is the 今天炒什麼 theme+catalyst read, which still needs bulk `news_catalyst` population. **DO NOT pick this up as "the next block"** — the home-IA sequence reads 1→6 and a future session will reach for it in order, but it cannot be built on the current tier. Blocks 1–4 are done; 5+6 wait on the tier decision, which is Jimmy's, not an engineering task. |
| **Example-query strings (home block 4)** | `home-example-queries.tsx` ships with DRAFT copy chosen because it parses, not because it is how a trader talks. 問財's equivalent works because the questions sound like someone speaking. | Awaiting Jimmy's own strings — 3–4 per tab. One-line edits; `tests/test_home_example_queries.py` is the guard rail (every string must parse or it falls through to the LLM, which interrogates instead of screening). |
| **Screen result page redesign** — *Jimmy's 4-point spec SHIPPED; one piece left* | Jimmy's 2026-08-07 reference: dense sortable table with switchable column groups, match count at top, add-to-watchlist + export. Was a card-per-symbol list with verbose reading chips and no numbers. **Shipped** as `/screen` (`components/screen/query-results.tsx`): search box retained at top, condition chips with parallel per-condition counts, default price/change/cap/volume columns, one column per screened condition carrying its VALUE, global ranking (quotes capped at 300, disclosed), 25-row paging, feedback footer (#303); fundamentals-by-symbol backend (#304); additional-metrics picker — quote / fundamental / technical column groups with range filtering and ranking on any column (#305); hand-add a ticker, URL-backed via `&add=`, badged, never counted as a match (#307). | **Remaining: add-to-watchlist + export.** Nothing blocks it. Valuation columns are live but only as good as the fundamentals data — see the bulk-refresh row in §5. |
| **One results surface for both query engines** — *scoped 2026-09-10, not built* | Home's search box and its "Traders ask" chips answer a question two different ways. A TECHNICAL query ("golden cross") lands on `screen_results` — basket, per-row "why this matched" chips, `as_of` byline, rank-by-return, promote-to-strategy. A FUNDAMENTAL one ("p/e under 15") lands on `/stocks/screener`, a different page with different chrome. Same box, same affordance, two products. **The scan half already supports unifying them**, verified against production: `POST /api/screen/scan {universe_id:"symbols", rules:[], symbols:[…]}` → `200 {matched:[…], readings:{}, as_of_date}`. So a fundamental basket renders on `screen_results` today. | **What blocks it is the RANK half, and it is a real asymmetry, not a wiring gap.** `rank` requires a `strategy`, and a fundamental query returns `strategy_json: null` — there are no rules to backtest per symbol, so "rank by the return of applying these rules" has no meaning for "P/E under 15". Scope is therefore **a no-rules mode on `ScreenResults`**: render the basket; render `fundamental_filters` (e.g. `["P/E under 15"]`) as a screen-level "why" in place of per-row `readings`, which come back `{}`; hide or repurpose the ranked columns and the "sign in to rank" slot. Everything else on that surface already works. Do NOT close this by pointing the fundamental branch at `screen_results` without that mode — the page would render a basket with an empty reason column and dead rank columns, which is worse than the two surfaces it replaces. Prerequisite fix already shipped in #366 (the branch pointed at `/stocks`, which has been Market Pulse since 2026-05-15 and reads no params — 543 resolved names were discarded in the browser). |
| **Template performance store** | Block 3 (quant strategies) deliberately ships with NO performance numbers: `perfContext` on templates reads like backtested returns but is hand-written prose, and no per-template store exists (`strategy_live_performance` is slug-keyed and lacks the columns; `BacktestRecord` has the metrics but never persists `template_id`). Cards show `evidenceTier` instead — a sourced claim about the idea, not an invented number. | Needs a store + a nightly backtest job. **Never surface `perfContext` as backtested.** |

| **Options: what to build next** | PRD-44 §11 lists five ways to use option data to inform users; the recommended order is holdings-aware protection and income (with the agent), then an options-activity card, then implied volatility against its own year. Steps 2–4 of the roadmap (placing through the broker, agent proposals, backtests) are not started. | Awaiting Jimmy. |

### Queued PRD packets (not yet started)

| Packet | Scope | Status |
|---|---|---|
| **Revamp — iOS first** ([`REVAMP_PLAN.md`](REVAMP_PLAN.md)) | The app becomes a Today screen on the user's own stocks, a Price tab with signals weighted by horizon, and one "Consider a trade" screen (payoff, odds, duration, momentum from the user's own entry, give-up and target). Reminders instead of in-app orders, two tabs. 13 PRs in 4 slices. | **Built 2026-12-06: all fifteen rows merged (#400 to #416).** Reminders and Ask ship switched off (`TRADE_MONITOR_ENABLED`, `ASK_ENABLED`); Jimmy turns them on. Still open, each his decision: delete the unlinked screens; a daily price refresh over the whole large-company list; clean 33 dead tickers out of that list; rate limits on the public routes; the website. Details in `agent-system/REVAMP_BUILD_WATCH.md`, "Delivery" |
| **Trending on Reddit and X** (revamp, Today and Ask) | A row of tickers and themes people are posting about, with post counts, and chat answers that can cite them. Designed in the revamp prototype. | **Parked by Jimmy 2026-12-05 until a data source is chosen.** Nothing checked: both platforms restrict and charge for their own data; third-party aggregators exist. First step is a provider and cost lookup. Today and Ask ship without it. |
| ~~**Custom Mode (PRD-16a / 16b / 16c)** — Signal Library + Composer + Active Execution~~ | ~~3-PRD sequential packet, 5–7 weeks total.~~ | **PRD-16a shipped 2026-06-09** in 4 sequential PRs (#161 catalog + schema + GET endpoint → #163 46 SignalProvider impls + preview endpoint → #164 KB match-templates endpoint + per-template metadata → #165 frontend bricks). Backend: 55 catalog primitives, `GET /api/signal-primitives` + `GET /preview` + `POST /signal-combos/match-templates`, 1316 backend tests (+135). Frontend: 4 bricks + standalone `/signal-library` page, 121 vitest tests (+22). **PRD-16b (composer UI)** + **PRD-16c (intraday + active execution)** remain in the packet — see HANDOFF for sequencing. PRD-16c depends on PRD-19 (done) + PRD-16a (done) + PRD-16b on `main`. |
| ~~**PRD-16b — Custom Build composer UI + multi-rule fold**~~ | ~~Drag-and-combine canvas consuming PRD-16a's catalog.~~ | **PRD-16b shipped 2026-06-09** in 3 sequential PRs (#167 backend schema + engine fold → #168 canvas + FlowDefinition + 4 bricks → #169 converter + symbol picker + "Use these defaults" wiring). Backend: `StrategyRule.{primitive_id, primitive_params, logic_with_prior}` + `custom_build` strategy_type + `_evaluate_custom_build_block` with left-to-right AND/OR fold; 1316→1334 backend tests, 0 regressions on all 22 existing strategy types (pitfall C verified). Frontend: `custom_build_mode` FlowDefinition + `<CustomBuildCanvas>` (3-pane: catalog/rules/recommendations) + `<CustomBuildRuleCard>` + `<CustomBuildRuleComposer>` + `<CustomBuildActiveExecutionScaffold>` (pitfall B placeholder) + canvas→`StrategyJson` converter + `applyTemplateThresholdsToRules`; 121→151 vitest tests. |
| ~~**PRD-16c — Intraday + multi-tier exits + active execution + live dashboard**~~ | ~~Adds intraday data support (5/15/30/60-min bars), multi-tier exit ladder, per-position state tracking, intraday monitor cron, live dashboard.~~ | **PRD-16c shipped 2026-06-09 (late)** in 8 sequential PRs (#171 IntradayBarService + intraday_bars cache → #172 engine `bar_resolution` + `ExitTier` schema + multi-tier ladder evaluator → #173 PositionState model + migration → #174 monitor cron + per-position throttle → #175 3 dashboard endpoints → #176 position-event email + catalog intraday metadata → #177 composer `<BarResolutionPicker>` + `<ExitLadderEditor>` → #178 live dashboard bricks). Plus 2 UX wire-up PRs in the same session: #179 replaced Chat-builder tile with "Build from scratch" on `<EntryModePicker>` + extended `custom_build_mode` chain (compose → backtest → review → save), #180 bridged the slug ↔ SavedStrategy UUID gap on `/api/strategies/{slug}` so `<ActiveExecutionDashboard>` renders conditionally on the public strategy-detail page. Backend: 1334 → 1431 tests (+97). Frontend: 151 → 182 tests (+31). 0 regressions on all 22 existing strategy_types (pitfall C verified after every additive engine change). |

**Custom Mode packet status:** ✅ **all three PRDs (16a + 16b + 16c) complete and end-to-end wired.** Home tile → composer → backtest → save → strategy detail (with live dashboard for intraday strategies). See `agent-system/WORK_LOG.md` "Current Session" for the architectural patterns codified and the small operational follow-ups still owed.

### Active-execution follow-ups (active-execution-v2 era)

| Item | Why | Status |
|---|---|---|
| **Cap on declared positions per user** | The intraday monitor cron's cost scales with OPEN positions, not saved strategies (the cron is scoped to `position_states WHERE is_open`). A per-user cap on the number of strategies-with-open-positions (or total open positions) bounds the abuse/runaway case + the AV intraday call volume. Likely a tier-gated cap in `entitlements.py` (Scout small / Strategist mid / Quant large), enforced in `declare_position`. | **TODO** — backlog. Not blocking; the cron is already efficient (open-position-scoped), so this is an abuse/cost guard, not a correctness fix. |
| ~~Signal-triggered ENTRY~~ | ~~Daily cron notifies "your strategy says enter X" → user buys + confirms a fill → declared position.~~ | **DONE 2026-08-19.** Smaller than written: detection already existed — `signal_cron` computes each strategy's signal daily and `flip_to_long` IS the entry signal, emailed and bannered like any other change. The gap was that its action link pointed at `?action=executed`, the same target an EXIT sends, so the user met "nothing has been sold… confirm what you sold". Entry links now carry `?action=entered` and land on `<EnteredFromEmail>`, which routes to the declare form. Structural, not cosmetic: an entry that never becomes a declared `PositionState` is invisible to the exit monitor, so the ladder the user configured never ran on the trade it was built for. |
| Dashboard owner-gate on the frontend | The dashboard render gate (`saved_strategy_id != null`) doesn't check viewer ownership, so a non-owner viewing a public active-execution strategy sees the dashboard try to load + hit owner-only 404s → error state. Cosmetic. | TODO |

### Composer flexibility (custom_build expressiveness)

Surfaced 2026-06-12 by Mr Gu's hand-written SpaceX-ripple strategy — a real-world cross-sectional screen the composer can't yet express. **Parked** (Mr Gu, 2026-06-12) after the data-correctness fix landed.

| Item | Why / scope | Status |
|---|---|---|
| **Multi-asset "filter → rank → top-K" composer** | The composer is single-symbol + boolean rules; real screens rank a *universe* and hold top-K. The engine **already has** the hard part (`_generate_cross_sectional_weights`, `cross_sectional_momentum`/`momentum_rotation`, schema `top_n`/`ranking_*`). Remaining: multi-symbol picker (FE — was planned as "PRD-16b-3"), a "rank & hold top-K" rule card, converter, and a modest engine "boolean-filter → eligibility → rank survivors → top-K" glue path. **Tier 1** (rank whole universe by one factor, reuse existing rotation type) ≈ 1 PR, mostly FE. **Tier 2** (filter-then-rank — the actual screen) ≈ 2–3 PRs. See WORK_LOG / this session's analysis for the breakdown. | **PARKED** |
| **Composite ranking score** (e.g. `0.6·mom_1m + 0.4·mom_3m`) | `ranking_measure` is single-metric (`Literal["total_return"]`) today; a user-defined weighted blend of primitives as the rank score is the one genuinely-new modeling bit. Defer behind Tier 2; rank by a single primitive for MVP. | PARKED |
| **`pct_below_high` primitive** (% below rolling N-day high) | Needed for a "freshness band" filter (`2% < dist_from_52w_high < 25%`) — no current primitive gives distance-from-high as a value (`donchian_breakout` is boolean-only). Small add: one `TechnicalSignalProvider` + catalog entry → band becomes two AND'd rules. Unblocks the last *single-asset* filter in Mr Gu's screen. | TODO (small) |
| **Risk-based position sizing** (e.g. 1% risk ÷ stop-distance → shares) + **event/date exit tier** | His script also sizes by risk and has a hard calendar exit (IPO date). `ExitTier` is %-only today; sizing is engine-default. Each is incremental, lower priority than the multi-asset core. | TODO |

> Context: the 2026-06-12 real-OHLCV fix (#199) already unblocked the **volume + range** primitives (`avg_dollar_volume`, `obv`, `atr`, `stoch`, …) in the single-asset composer backtest — they now compute on real `price_bars` data instead of fabricated `volume=1.0`/`high=low=close`.

### Signal Catalog v2 → Market Screener sequencing (decided 2026-06-16)

The catalog v2 work (PRD-22) pivoted toward the **Market Screener** (PRD-23) — the productized form of the parked "multi-asset filter → rank → top-K composer" item above. Agreed plan (Mr Gu, 2026-06-16):

1. **Finish PRD-22c** (composer kind-dispatch) — the foundation the screener reuses. Scope-corrected to include the **engine operator-dispatch** (widen `StrategyRule.operator`/`threshold` + extend `_apply_rule_threshold` for `fires`/`crosses_up`/`in_range`/…) that 22c wrongly punted to 22b, plus the additive `reading` + `intent_group` catalog fields (intent-first composer). 4 slices: (a) engine foundation → (b) reading layer → (c) widgets → (d) kind-filter + `composes` drawer. **In progress.**
2. **Build the PRD-23 thin slice (23a)** on the frozen 72-primitive catalog — prove the universe → scan → ranked-basket loop works **end-to-end on live data** before expanding. DoD = a real working demo, not just unit tests (Mr Gu's bar).
3. **Backfill PRD-22b's remaining families incrementally** once the screener is live — each a small additive PR that immediately makes the live screener more powerful. Better feedback loop than 3 weeks of speculative editorial before the feature exists.

**Catalog freeze LIFTED 2026-06-16** — the screener loop is proven live (PRD-23a/b shipped, real S&P snapshot warmed), so step 3's incremental 22b backfill is underway. Shipped: PRD-22a semantics (#203), 22b 52-week-extrema (#204) + RVOL/Chandelier/TTM (#205), MA/MACD events + RSI/Stoch/ADX events (#215, catalog 69→87), **Bollinger + Supertrend + Anchored VWAP + momentum_acceleration + Heikin-Ashi + divergences (#218, catalog 87→110)**. **Remaining 22b families** (spec'd in PRD-22b §3.1/§9 + the v2 catalog spec, resumable as 1-PR adds): Fundamental + Events (PEAD / days-to-or-since-earnings / est-revision cross / insider surge — need new AV endpoints / earnings calendar), the 2 cross-sectional momentum z-scores (`momentum_12_1_zscore` / `momentum_composite_zscore` — need universe standardization), and the 2 RSI failure swings (distinct multi-point Wilder pattern).

**PRD-22b catalog backfill — slices 1-6 SHIPPED (2026-06-16):** branch `claude/feat/prd-22b-catalog-families` shipped slices 1-2 (#215, catalog 69→87), then slices 3-6 (**#218, squash `34730c2` on main, catalog 87→110, +23 primitives**). Each slice was a small additive PR (new `TechnicalSignalProvider` subclasses + catalog entries + `_READINGS` headlines + a mirror test file, no migrations); all 23 are local providers that auto-join the daily screener snapshot. Descriptions sourced from the v2 spec prose (editorial gate = PR review). Slices 3-6 (per #218) shipped:
  - **Slice 3 (`05b9c24`) — Bollinger (+6):** `bb_bandwidth` (VALUE), `bb_squeeze` (REGIME), `bb_squeeze_fire` (EVENT, ±1), `bb_walk_upper` (EVENT), `bb_tag_upper`/`bb_tag_lower` (EVENT); all compose on `bbands`. %B intentionally NOT re-added (`bbands` already emits %B). Extracted a shared `_bollinger_bands` helper and refactored `bbands` onto it (the composes contract).
  - **Slice 4 (`f749ce9`) — Supertrend ×3 + Anchored VWAP ×3:** `supertrend` (VALUE), `supertrend_flip` (EVENT ±1), `supertrend_above_price` (LEVEL); `anchored_vwap` (VALUE), `distance_to_anchored_vwap` (DISTANCE), `price_above_anchored_vwap` (LEVEL). Supertrend uses a stateful O(n) carry-forward (`_supertrend`). AVWAP v1 anchors to a trailing window; a fixed-date / most-recent-earnings anchor is deferred (needs the earnings-calendar source).
  - **Slice 5 (`a30a241`) — momentum_acceleration + Heikin-Ashi ×3:** `momentum_acceleration` (VALUE); `heikin_ashi_trend` (REGIME), `heikin_ashi_consecutive` (VALUE, signed run length), `heikin_ashi_color_flip` (EVENT ±1). `_heikin_ashi` helper; HA got a `smoothing` param (the model requires ≥1 param, and "smoothed HA" is the spec's own variant). `momentum_12_1` skipped (already ships as `time_series_momentum`); the two cross-sectional z-scores deferred (see below).
  - **Slice 6 (`a6aca2b`) — divergences (+7):** a numpy peak/trough detector (`_pivot_indices`, `_divergence_signal`; NOT scipy, which isn't pinned), then `macd_bullish_divergence`, `macd_bearish_divergence`, `rsi_bullish_divergence`, `rsi_bearish_divergence`, `rsi_hidden_bullish_div`, `obv_divergence_bullish`, `obv_divergence_bearish` — each unidirectional (+1/-1), held `order` bars from confirmation so the daily snapshot catches a recently-formed divergence. The two RSI failure swings deferred (distinct multi-point Wilder pattern).
  - **One real bug (caught in pre-test smoke):** `momentum_acceleration` first compared raw cumulative returns (`ret_3mo - ret_9mo`), which is biased — a 9-month cumulative return is mechanically larger than a 3-month one (compounding), so it tracked trend *magnitude*, not acceleration (a strong steady uptrend read ≈ -38). Fixed to compare per-month rates (`ret_3mo/3 - ret_9mo/9`): accelerating → positive, steady → ~0, fading → negative.
  - **Helper extractions for the composes contract** (across the whole backfill): `_macd_lines`, `_adx_components`, `_bollinger_bands`, `_supertrend`, `_heikin_ashi`.
  - **Verification:** full backend suite **1965 passed, 20 skipped**; static-import smoke 123 routes OK. 4 new test files (~39 tests): `test_bollinger_event_providers.py`, `test_supertrend_avwap_providers.py`, `test_momentum_heikin_ashi_providers.py`, `test_divergence_providers.py`.
  - **Remaining 22b families** (all deliberately deferred): (1) **Fundamental + Events** (PEAD, days-to/since-earnings, est-revision cross, insider surge) — need an earnings-calendar data source. (2) **2 cross-sectional momentum z-scores** (`momentum_12_1_zscore`, `momentum_composite_zscore`) — need universe standardization (the per-symbol snapshot can't compute them). (3) **2 RSI failure swings** — a distinct multi-point Wilder pattern.
  - **Editorial follow-ups carried from #215:** (1) `macd_histogram_flip` emits a byte-identical series to `macd_signal_cross` (kept distinct only by `output_kind`) — confirm or switch to a histogram-inflection detector. (2) `intent_group` on all new primitives auto-derives from category (unused in UI) — gets corrected wholesale when the intent-taxonomy research lands.

**Why not finish all of 22b first:** the screener's risk is its new architecture/UX, not primitive count; new primitives are additive (no rework); finishing the catalog first front-loads the low-uncertainty work and defers validating the uncertain thing. **PRD-23 packet** (HANDOFF + sliced PRDs, mirroring the catalog-v2 packet): `agent-system/plans/HANDOFF-livermore-market-screener.md` + `PRD-23a-screener-backend-spine.md` (snapshot + scan + rank) + `PRD-23b-screener-mode-ui.md` (flow + composer + results) + `PRD-23c-screener-track-intraday.md` (save→notify + intraday). The §4 "Multi-asset filter → rank → top-K" parked item is now **superseded by PRD-23**.

**PRD-23c status (2026-06-17) — Discover → Track:** PR1 (#220, save→track→notify backend core) + PR2 (#221, reads + working "Save + track" CTA) **shipped + merged**. A Strategist+ user can save a standing screen and the 23:30-UTC cron alerts them on each NEW basket entrant (transition-only). **Remaining:**
- **PR2c — saved-screen view + rough-edge fix (NOT optional; PRD-23c §3.3 DoD).** PR2 left a gap: a saved screen is a `SavedStrategy` (`kind="screen"`), and `GET /api/strategies` (`list_saved_strategies`, `app/api/routes/saved_strategies.py:54`) returns ALL of a user's SavedStrategies with **no filter** → a saved screen **leaks into "My Strategies"** and would render broken on the strategy-detail page (which expects a backtest). Fix: **(a)** filter `kind=="screen"` out of the strategies list (or route screens to their own view); **(b)** ship the standalone **`/screens/[id]` dashboard** (current basket + entrant/exit history via `GET /api/screen/saved/{id}`) + a **"My Screens"** list. The backend reads already exist (#221: `GET /api/screen/saved` + `/saved/{id}`).
- **PR3 — intraday snapshot (genuinely optional; the spec's "the option").** Warm a `resolution='intraday'` `signal_snapshot` on the PRD-16c FMP cadence so the scan runs mid-session; tier-gate intraday screens. Daily screening already works — additive value, not a gap.
- **Editorial follow-up:** `_db_sector_membership` is duplicated (route `screen.py` + `saved_screen_service.py`) — unify into one shared screener helper (the same sector-label-normalization TODO applies to both).

**PRD-23a v1 follow-ups (deferred from the pre-merge review of PR #212):**
- **`/api/screen/rank` — trap #13 + run-quota** (deferred from review, not a blocker): rank backtests the matched subset sequentially while holding the request `db`; on a cold-cache symbol each `BacktestEngine.run` can `await` an AV fetch with the conn checked out. Bounded today by sign-in gating + `top_k<=200` + the warm-cache short-circuit, but before `/rank` is heavily trafficked: (a) use a fresh `SessionLocal()` per backtest (requires threading a sessionmaker so the in-memory e2e test still works), and (b) wire a per-tier run quota (Scout cap). Code comment marks the spot in `screen.py`.
- **Param-override screening**: the daily snapshot is default-param only; a rule overriding an indicator *period* is scanned at default and surfaced via `default_param_primitives` (the rank re-backtests precisely). To screen precisely, warm a snapshot column per distinct param-set (or compute on-the-fly for the matched subset).
- **Fundamental snapshot**: the 17 fundamental / AV-endpoint primitives are excluded from the daily price snapshot (would need the live fetch §3.3 forbids); a separate slower-cadence fundamental snapshot would let the screener filter on value/quality/sentiment.
- ~~**Sector-label normalization**~~ ✅ **SHIPPED #250 (2026-06-25),** then ✅ **RE-FIXED AT THE SOURCE (2026-08-05).** Canonical GICS end-to-end: `app/data/russell3000_sectors.py` + `POST /api/admin/backfill/sectors` normalize `SymbolCache.sector`; the picker offers GICS labels; `_db_sector_membership` intersects the standing union. Fixed a verbatim-match bug that had silently broken 6/11 sectors (picker sent FMP labels, DB stored GICS).
  - **Why it came back:** #250 normalized the *data* but not the *write path*. `fundamental_service._upsert_symbol` re-wrote `sector` from the FMP profile on **every company-page view**, so rows drifted back to FMP labels one page view at a time — 64 rows in the six weeks after #250, plus 518 rows carrying the literal string `'nan'` from `seed_symbols.py` (pandas `float('nan')` is truthy, so its `or ""` guard never fired). The lesson is the general one: normalizing stored data without normalizing the writer buys weeks, not a fix.
  - **Now:** `app/data/sectors.py::normalize_sector()` is the single choke point all three writers go through, `scripts/normalize_symbol_sectors.py` repairs existing rows, and `tests/test_sector_normalization.py` pins the invariant. `value_chain_classifier` was re-keyed to GICS in the same PR — it had been keyed on FMP labels while reading GICS rows, so value-chain role and cyclicality were silently `None` for most companies.
- ~~**Extensible prewarm-universe registry (+ Nasdaq-100 as the first add)**~~ ✅ **REGISTRY SHIPPED #249 (2026-06-25).** `app/data/standing_universes.py::STANDING_UNIVERSES` is the single source of truth — the resolver, scan/save validators, the daily warm (warms the **union**), and the frontend tiles all read it. **Russell 3000 was the first add** (bars backfilled via the #248 job, warmed live). NOTE: the proposed `GET /api/screen/universes` endpoint was NOT built — the frontend still hardcodes the 2 standing tiles (fine until there are many).
  - **Nasdaq-100 is now trivial** — one `STANDING_UNIVERSES` entry + a one-time `price_bars` backfill for the ~15–25 NDX names not already warm (`POST /api/admin/backfill/universe`), then `POST /api/admin/snapshot/warm`. Market Pulse "NDX Top Movers" reuse still available (`_build_top_assets(NASDAQ100_TICKERS)`, additive, SPX untouched — expand-only invariant).
  - **R3000 deferred fast-follows (2026-06-25, agreed):** (1) **liquidity floor** on R3000 presets — microcaps surface junk in `best_momentum`-type screens; shipped raw deliberately, tune the floor against real results. (2) reconcile the **6 AV-drift class shares** (AKE, BF.A, BF.B, GEFB, HEIA, LENB — AV wants the hyphen form, e.g. `BF-A`) if their bars are wanted. **The FMP half of this is fixed** — PR #295 moved the dot→hyphen translation into `FMPClient._get` after an audit found 7 of 10 symbol-taking methods missing it; only a single-letter suffix is translated, so CN tickers (`000001.SZ`) are untouched. The *Alpha Vantage* side is still open. (3) `pct_below_high` primitive (listed under Composer flexibility above).

---

## 4b. Market Pulse v2 — Phase 1 status

The Market Pulse v2 redesign shipped to `/stocks` via PRs #56–60, then
the four real-data sub-phases shipped 2026-05-22 (PRs #61–62, #64–65).
Phase 1 is essentially done — only 1g and the LLM prompt rewrite remain.

| Sub-phase | Scope | Status | PR |
|---|---|---|---|
| ✅ **1a** | Promote v2 → /stocks | shipped | #56 |
| ✅ **1b** | LLM narrative service | shipped | #57 |
| ✅ **1b-extra** | Real index values via FMP `^DJI`/`^IXIC`/`^GSPC`/`^RUT` | shipped | #58 |
| ✅ **decimal-fix** | Sentence-splitter regression | shipped | #59 |
| ✅ **2-col layout** | MarketBrief narrative on left, takeaways on right | shipped | #60 |
| ✅ **1c** | Real macro signals — CPI YoY + 10Y Treasury via AV; mock Growth + Stress pending FRED key | shipped | #61 |
| ✅ **1d** | Real sector ETF-vs-SPY comparison series in the click-expansion chart | shipped | #62 |
| ✅ **1e** | History Rhymes backend (`macro_similarity_service.py` — cosine over 5y of 5d return vectors across 6 macro ETFs) | shipped | #64 |
| ✅ **1f** | Screener preset filter logic — 9 presets, real counts + tier gating via 402 envelope | shipped | #65 |
| 🚧 **LLM prompt rewrite** | Replace generic system prompt with Jimmy-provided financial-news-summary prompt | ~30 min | **Waiting on Jimmy to share the prompt** (2026-05-22) |
| ⏳ **1g (new)** | Top news sidebar in MarketBrief right column (replaces the temporary 2-col layout that just shows watch_items there) | ~4-5h backend + ~1-2h frontend | Per 2026-05-22 feedback. Backend: news service (use `market-news-analyst` skill pattern OR extend PRD-09 sentiment provider). Frontend: 4-6 news headlines, refreshed hourly, linked to source. |

### Follow-ups from the 1c–1f ship

| Item | Trigger | Effort |
|---|---|---|
| ~~Set `FRED_API_KEY` on Railway → swap Growth + Stress macro signals to real FRED data~~ | ✅ Shipped — `FRED_API_KEY` env var set on Railway; `FREDClient` + builders for CFNAI (Growth, since ISM PMI is no longer FRED-hosted post-2017 licensing) and BAMLH0A0HYM2 (Stress / HY OAS) in `apps/api/app/services/`. Mock fallback preserved when key missing or FRED unreachable. | Done |
| Replace `positive-catalyst` curated basket with news-sentiment query | When PRD-09 sentiment coverage is dense enough to be a useful screen | ~2-3h |
| Replace `community-confirmed` curated basket with vote/watchlist rollup query | When community engagement hits scale | ~2-3h |
| Replace `rising-attention` curated basket with real volume_ratio across the stocks universe | Backend addition; small | ~3-4h |

---

## 5. Engineering debt

| Item | Source | Effort | Trigger |
|---|---|---|---|
| Adjusted closes for stocks nobody opens stay on their old basis | #397 (2026-11-28) puts a symbol's adjusted closes on today's basis only when someone opens its chart or backtests it (`price_basis_service`). The screener snapshot and the signals over the 3,000-symbol universe still read the stored rows: small dividend errors, and a split in an unopened symbol would show as a cliff. Fix: a scheduled trickle that reconciles a fixed number of symbols a day, oldest reconcile first, inside the same daily row allowance. Check Railway disk first (trap 10): the whole universe is roughly 10 million row rewrites | ~1 day | A wrong screener signal traced to a dividend or split, or before the screener is marketed |
| A backtest of more than 26 symbols may run once on the old adjusted basis | `PriceBasisService.settle` waits only for universes of 26 symbols or fewer (`AWAIT_MAX_SYMBOLS`), and for 20 seconds; a larger one is reconciled behind the test, so the first run of the day can use stale rows. Options: wait longer for large universes, or tell the user the run used prices still being corrected | ~0.5 day | A Quant-tier user reports two different results for the same large-universe test |
| The first chart view after a dividend or split shows the old rows | The chart endpoint starts the reconcile behind the request (#397) and serves what is stored; the next view is right. For a split that is one view with a cliff. Option: wait briefly (about 2 s) for the reconcile when the newest stored bar carries a split | ~0.5 day | The first split in a stock users watch |
| A reconcile downloads the full history a second time | In `get_cached_bars`, `ensure_history` and then `price_basis_service` can each fetch the same symbol's full series in one request. Pass the bars already downloaded to the reconcile | ~0.5 day | Alpha Vantage rate-limit errors with `fetch_type = 'basis_reconcile'` in `data_fetch_logs` |
| `bars_upserted` in `data_fetch_logs` is rows sent, not rows inserted, for `daily_full` | `result.rowcount` is -1 for a multi-row `INSERT ... ON CONFLICT` on Postgres with psycopg 3, and `PriceCacheService._upsert_bars` falls back to the chunk size. Found 2026-11-28; the reconcile counts from `RETURNING` instead. Same change there makes the log truthful | ~1 h | Anyone sizing disk growth from that column |
| After linking a broker in the iOS app, the sign-in sheet lands on a dead page | `return_url_for` sends the user back to `livermorealpha.com/account/brokerage`, and the site answers 402 while Vercel has it paused (2026-11-23). The link itself succeeds; the user has to close the sheet themselves. The app should be the return target (a URL scheme), as SnapTrade's mobile guide describes | ~half a day | Before anyone outside the team links a broker from the phone |
| 1D and 1W charts: compare with the S&P 500 | The daily ranges show "vs S&P 500"; 1D and 1W show the stock alone. Needs SPY's intraday bars alongside. | ~0.5 day | When someone asks for it |
| A page for a saved screen in the app | Notices from a screen can be read and muted, but "Open screen" has nowhere to go: the app has no screen page (Jimmy, 2026-11-23: "screen page later"). Name, rule, the stocks in it now, its alerts. | ~1 day | Next after the notice inbox |
| The daily digest email ignores mutes | `daily_digest_job` lists every strategy; a strategy muted from the Actions tab still appears there. | ~0.5 day | When digests are switched on for real users |
| The share ticket's "Turn on trading" button dead-ends at Schwab | Seen on Jimmy's account 2026-11-23: the ticket offers it, SnapTrade's page then says "Trading is not available for Schwab through this connection." `trading_support` does not come back `False` for Schwab, so the app cannot tell in advance. Fix: decide from a source that is right for the key in use (ask SnapTrade which field that is, or keep a dated list from their broker access guide), then show the hand-off instead of the button. | ~0.5 day | Before the share ticket is shown to anyone with a Schwab, Robinhood, Fidelity, IBKR or Vanguard link |
| Remember that a plan's order was placed | The option ticket reads the broker's order list on demand and stores nothing (2026-11-23). Saving the result on the plan needs a column on `option_plans` and a refresh rule. | ~1 day | Once the read-back is proven on real accounts |
| Whether a first-time link should ask for trading | Links are read-only and trading is turned on per account from the order ticket (2026-11-23). Asking at first connect saves a second broker login for people who came to trade and asks more of people who only wanted to see holdings. `connection_type="trade-if-available"` is the one-line switch | Decision, then minutes | Jimmy's call |
| Frontend lint debt (**92 errors** on 2026-11-20, up from 26) | `npm run lint` on `main`; mostly render-purity and `no-explicit-any` | half a day | Clear it, then add lint to `web-ci.yml`. Until then lint is not a CI gate, which is how it grew |
| Rate-limit the public `POST /api/search/parse` | Unauthenticated and LLM-backed on the fallback path — real cost/abuse exposure. Noted repeatedly since 2026-07-30. | ~1h | Before any public launch push, or on the first anomalous spend |
| Chinese queries silently fall through to the LLM | The 中文 toggle switches UI copy only; `screen_rule_parser`/`screen_filter_parser` are English-only regex, so 均线多头排列 extracts nothing. **Jimmy explicitly declined to invest in Chinese parsing 2026-08-07.** `tests/test_query_vocabulary.py` documents the gap. | Own project | Only if CN becomes a priority — do NOT start this as a "fix" |
| Sentiment pre-warmer background job (Top-100 S&P 500 every 3h via APScheduler) | Was a "low" priority in WORK_LOG.md | ~2h | When sentiment dashboards show staleness in user-facing pages |
| Market snapshot staleness bug | `fix/market-snapshot-staleness` branch (does it still exist?) | Unknown | Low priority |
| Remove diagnostic console.log in `research-workspace.tsx` | PR #7 cleanup | done in PR #9 ✓ | — |
| Postgres migration smoke test in CI for Stage 4/5/6 tables | DEFERRED.md | ~30 min | Stage 4 OR 5 OR 6 production deploy regresses |
| HTML-escape user-controlled strings in email templates | `apps/api/app/emails/welcome.py` and `apps/api/app/emails/signal_alert.py` interpolate `user.display_name` and `saved_strategy.title` directly into the HTML body. Risk is bounded (modern mail clients sanitize XSS) but a malicious title could break layout. Surfaced by PR #88 master-merger review. | ~30 min for `html.escape()` wrappers, or systemic when the React Email migration happens | When template count grows past ~5 OR any rendered-email regression report |
| Market Pulse cold-path opt — **batch `_load_bars`** | `_build_top_assets` (US) and `_build_cn_top_assets` (CN) in `apps/api/app/services/market_pulse_service.py` run a per-symbol `_load_bars()` query inside the loop — ~500 round-trips per cold compute. Replace with one batched `SELECT * FROM price_bars WHERE symbol IN (...) AND trading_date >= cutoff`, group in Python. Same pattern likely worth applying to `_build_sector_card`, `_build_index_card`, `_build_macro_card`. | ~2h | Railway bill estimate climbs past ~$7/mo OR a new caller of these functions appears that can't benefit from PR #138's pre-warm (e.g. per-user filtered Top Movers). See `docs/LEARNINGS.md` "N+1 queries are the dominant slow path." |
| Market Pulse cold-path opt — **cap CN candidate pool before N+1** | `_build_cn_top_assets` fetches market-cap-ranked symbols then computes CMF for ALL of them (~500), sorts, slices to top 10. Better: fetch market-cap-ranked, slice to top 50–100 in SQL, THEN compute CMF only for those. Smaller change than the batch fix above; complementary. | ~30 min | Same trigger as batch-`_load_bars` row above. |
| Market Pulse CN — **restore intraday freshness on US-listed China ETFs** (PR #138 "Option B") | PR #138 skipped the FMP live overlay for CN entirely. That removed wasted FMP calls for A-shares (`.SZ`/`.SS` — FMP doesn't have them) but also dropped intraday updates on the US-listed China ETF cards (FXI, KWEB, MCHI, CQQQ, FLCH, CHIE) and macro cards (VXX, UUP, TLT, HYG). The refined fix: filter `.SZ`/`.SS` out of the symbols passed to `live_quote_service.get_quotes`, keep the overlay for everything else. Restores intraday freshness on ~10 cards during US market hours while preserving the speed win. | ~15 min | When a CN user notices stale FXI/KWEB prices during US trading hours. Until then, the EOD-only display is acceptable since A-shares (the dominant CN signal) were always EOD anyway. |
| **Watch Railway monthly bill** — revisit Market Pulse perf debt if cost climbs | PR #138's pre-warm adds ~80s of background compute every 4 min. As of 2026-06-05 the bill is ~$2.97 spent / $5.10 estimated on the $5 Hobby plan — memory (93%) dominates, pre-warm contribution is negligible. If the estimate creeps past $7/mo, audit whether pre-warm overhead is responsible and consider the batch-`_load_bars` + candidate-cap fixes above. | 5-min dashboard check first; ~2.5h of code if action needed | Weekly review. Railway → Project → Usage → "View Cost by Service." |
| **Audit catalog primitives that are present in the snapshot but never populate** — *guard SHIPPED; run the sweep post-deploy* | **Guard landed** (`signal_snapshot_service.py`): (1) `DEGENERATE_SNAPSHOT_PRIMITIVE_IDS` denylist excludes `rank_composite_score` from the warmed + scannable vocab — a rule over it now reports `unsupported` (explicit) instead of silently matching 0; (2) `compute_snapshot_coverage()` computes per-primitive coverage; (3) `warm_universe` runs it after every warm and **logs a WARNING** naming any primitive that's all-null/all-zero across the universe. **Remaining:** after this deploys + the snapshot warms, read the Railway log line `signal_snapshot coverage: N primitive(s) degenerate …` and add any newly-surfaced ids to `DEGENERATE_SNAPSHOT_PRIMITIVE_IDS` (a one-line change each). Other dead primitives beyond `rank_composite_score` are still unknown until that sweep runs against live data. | ~15 min (read the warm log + encode findings) | **Before** adding more composer-backed screener presets (PRD-24a §6) — but the denylist + warning now make the trap loud instead of silent. |
| **Fundamentals have no bulk refresh — every gap needs a manual run, and drift resumes the same day** | `SymbolCache.pe_ratio` / `dividend_yield` / `market_cap` / `beta` / 52w range are written by exactly two paths: `fundamental_service._upsert_symbol` on a **company-page view** (one symbol, only when older than `_CACHE_TTL_HOURS = 24`), and `scripts/backfill_fundamentals.py` **run by hand**. There is no cron in `app/jobs/` and no lifespan warmup. So coverage is an accident of which script ran last and whose pages people opened. **Measured 2026-08-13** on a seeded 400-symbol sample of the R3000, before and after that day's run (2542 updated / 728 genuinely unprofitable / 26 failed, **3h27m wall clock**): `sector` 100% → 100%, `pe_ratio` 70.5% → 70.8%, `dividend_yield` 63.2% → 63.0%, **`market_cap` 1.8% → 99.2%**. Market cap was the real emergency and nobody had measured it: `backfill_fundamentals.py` was already fetching the profile that contains it and discarding the value (fixed #318), while four presets and both market-cap screener filters read it — `min_market_cap=2e9` returned 99 names before and 1,677 after. The pre-#283 percent-shaped dividend rows are gone (0 remaining), and #317 added a write guard (`sane_dividend_yield`) plus a read guard on both screener filter sites so such a row cannot be reported as a yield even if one reappears. **Real fix — the whole point of this row:** the manual loop is structural, not a chore. A full sweep is ~5,100 FMP calls at ~5s/symbol = **3.5 hours**, which rules out a nightly full refresh and argues for **lazy refresh driven by traffic**: a screen returns immediately from stored data and queues the N stalest symbols in that universe for background refresh, with a cron only as a floor so untouched corners still converge. Self-healing, proportional to use, nobody runs anything. Same missing-persistence shape as the template-performance store (§4). | ~1 day for lazy refresh + coverage reporting; ~3.5h per manual run in the meantime | **Design agreed in principle 2026-08-13, not yet specced.** Sizing depends on the FMP plan's rate ceiling — ask Jimmy before choosing a tick rate. Health metric: sample 400 R3000 names via `GET /api/screener/by-symbols` and count non-null per column; surface it on `/health` so a gap is loud rather than something a person trips over. |
| **`price_bars` holds no ETFs or ADRs — the Timing Engine is blind to whatever a user trades outside the equity universe** | The warmed universe is S&P 500 + Russell 3000 *equities*. Measured 2026-08-28 on the live account by direct query, during the PRD-43b P0 live run (#356): **zero rows** for `UVXY`, `SQQQ`, `SVXY`, `VIXY`, `VIXM`, `GOLY`, `ICVT`, `BHP`, `UMC`, `ERO` — and none for `^VIX` or `VIX` under either ticker. That is **10 of 33 traded symbols**, and it cost **24 of 57 episodes**: `UVXY` alone carried 15. So the WHEN section measured 58% of that account's record and silently omitted its most-traded instrument. The engine degrades correctly (`no_price_history`, named per symbol) rather than fabricating, so this is a **coverage** problem, not a correctness one — but for a vol-ETF trader the lens is close to useless, and 43c's allocation weights will inherit the same hole. **Two parts:** (a) backfill common ETFs/ADRs — the leveraged and inverse vol complex, sector and index ETFs, the ADRs that show up in retail books; (b) `^VIX` specifically, which PRD-43b §3.5 listed as *unverified* and is now **verified absent**, so the market-context group can never populate its volatility feature. ⚠ Trap #10 applies — check Railway disk headroom before ingesting; the R3000 backfill filled the volume once already. | ~2–4h for a scoped ETF list + a backfill run; unknown for a general "whatever the user traded" ingest | **Deferred by Jimmy 2026-08-28** — do not start speculatively. Trigger: the WHEN or HOW MUCH section ships to a real user whose coverage is under ~80%, or the first support report of "my biggest position isn't in here." Until then the honest fix is copy: the surface must state the measured share, never imply the whole record. |
| **Startup-warmup Postgres deadlock occasionally fails a deploy** | The concurrent lifespan warmups can deadlock on Postgres. On 2026-06-18 deploy `c570b80e` failed: `psycopg.errors.DeadlockDetected` in `_warmup_market_pulse_loop` (`main.py:543`) poisoned the shared transaction → `InFailedSqlTransaction` cascade → healthcheck timeout → container stopped. **It self-heals** — Railway's retry (`00660056`, same code) started clean — so prod stays up on the prior container (trap #11 pattern), but a deploy is marked failed and the new code lands one retry late. Intermittent (a lock-ordering race between the market-pulse warmup and the snapshot/GSPC warmups, all touching `price_bars`). **NOT caused by any one PR** (the #240 snapshot-audit code is absent from the trace; if anything it reduces warm work). Fix options: serialize/stagger the lifespan warmups so they don't contend, OR add a bounded deadlock-retry on the market-pulse warmup tick. Sensitive `main.py` lifespan area — traps #21/#22 apply (don't share asyncio primitives / don't block the loop). | ~1–2h (stagger warmups + verify under a cold deploy) | When a deploy fails the healthcheck and the logs show `DeadlockDetected` in a warmup. Until then it's a self-healing annoyance, not an outage. |

---

## 5b. Reachability guards — the "shipped but nobody can reach it" class

**Raised by Jimmy 2026-08-23**, after the same failure landed five times in
one week's execution work. Agreed as backlog rather than in-line work.

### The pattern, stated precisely

Not "we forgot to build the UI" — in every case the UI existed. It is a
**reachability break: a merged capability whose entry condition is false for
every real user.**

| # | PR | what shipped | why nobody could reach it |
|---|---|---|---|
| 1 | #327 → fixed #331 | daily position monitor | dashboard gated on `bar_resolution !== "daily"` |
| 2 | #331 missed one → #337 | same gate, second copy | `/account/strategies/[id]:44`, where every SignalCard lands |
| 3 | #334 + #336 → #338 | brokerage connect + order placement | `connectBrokerage()` had **zero callers**, so `registered` was false for everyone, so `<PlaceOrder>` never rendered |
| 4 | — → fixed #340 | daily strategies | `_link_saved_strategy` refused the row, so "My strategies" was empty |
| 5 | — → fixed in the Step 4 PR | positions grid | read only `IntradayBar`; a daily position had no price and no distance-to-tier |

**Why tests never caught any of them.** Every test constructs its own
preconditions — backend tests call the endpoint directly, component tests
mount with props that satisfy the gate. Nothing asserts that a real code path
*produces* those props. The bug lives in the gap between what a test builds
and what production builds, which is precisely where no test looks.

### Two guards, because there are two sub-classes

**A. Zero callers** (case 3). Mechanical and cheap:

```bash
for fn in $(grep -o "^export async function [a-zA-Z0-9_]*" src/lib/api.ts | awk '{print $4}'); do
  n=$(grep -rl "\b${fn}\b" src | grep -v "^src/lib/api.ts$" | grep -vE "__tests__|\.test\." | wc -l)
  [ "$n" = "0" ] && echo "unreachable: $fn"
done
```

Run 2026-08-23: **15 hits.** Most are legacy; three are live gaps, listed
below. Needs an allowlist for genuinely-retired helpers before it can gate CI.

**B. A product decision inlined as a literal** (cases 1, 2, 4, 5). The real
culprit: `bar_resolution !== "daily"` was used as a proxy for "is this
strategy live?" in five-plus places. When the product inverted, all of them
had to flip and nobody could find them all.

Fix shape: **name the decision, define it once, ban the literal** — the same
shape as `test_snaptrade_readonly_guard.py` and
`test_exit_ladder_signoff_guard.py`, both of which demonstrably bite when a
violation is planted.

**C. The human backstop.** One line in the PR checklist: *"What does a user
click to reach this, and what makes that control appear?"* If the answer is
"nothing yet," the PR says so. That question was never asked on #334 or #336.

| Item | Effort | Trigger |
|---|---|---|
| Guard A — caller check + allowlist, wired into CI | ~30 min | Before the next slice that adds an API helper |
| Guard B — `isTracked()` named predicate, raw `"daily"` comparison banned outside it | ~30 min | Same |
| Guard C — PR checklist line | 5 min | Any time |

### Live reachability gaps found by the 2026-08-23 sweep

| Helper | Consequence | Effort |
|---|---|---|
| **`deleteSavedStrategy`** | **No delete control exists anywhere in the UI.** Scout's cap is 10 saved strategies, so a Scout user hits the wall with no way out but upgrading. Worse: the cap counts `BacktestRecord` rows with a slug while delete removes a `SavedStrategy` row — **different tables**, so even with a button it would not free a slot. Decide whether the wall is intended monetization before building anything. | ~1h + a product decision |
| `listTickerAlerts` | Users can subscribe to ticker alerts (`subscribeTickerAlert` is wired) but no surface lists or manages what they are subscribed to. Subscribe-only. | ~1h |
| `getSavedStrategySignal` | The read side of "Watch it" — shipped in the `track` step (#341). A user subscribes to signal alerts and nothing in-app shows the signal state. | ~1h |

Twelve further zero-caller helpers look like genuine legacy (`parseStrategy`,
`getFundamentalProfile`, `getAnonymousEntitlements`, …) and want deletion
rather than wiring — but that is a read-through, not an assumption.

---

## 6. Pending external dependencies

| Item | Blocking on | Effort once unblocked |
|---|---|---|
| Alpha Vantage: commercial terms for option data | Jimmy to ask Alpha Vantage. Their notice describes live option data as for "personal non-professional use" and sends commercial users to sales; the options builder shows last-close option prices to users. Live prices also need their 600 or 1,200 requests/min plan. | None for last-close prices. Live prices: a small client change (PRD-44 §5) |
| **Schwab: orders from the app** | Jimmy to apply for Schwab's commercial Trader API (developer.schwab.com, "Accounts and Trading", callback `https://connect.snaptrade.com/oauth/callback`), then send the keys to SnapTrade. Schwab decides case by case. Until then a Schwab link is read-only and the app says so; Fidelity, Robinhood, Interactive Brokers and Vanguard are read-only on SnapTrade with no such route | None in code: the "turn on trading" path already exists |
| Reddit API credentials (`REDDIT_CLIENT_ID` + `REDDIT_CLIENT_SECRET`) | Reddit approval (applied; awaiting response) | 1 min env var set on Railway |

---

## 7. Traffic-gated work (links only)

The full **~30 items** in [`docs/DEFERRED.md`](DEFERRED.md) are deferred
because they need real user traffic to validate. Don't duplicate the
list here. Top-of-list watchers — the moment any of these tripwire
log lines fires, the corresponding item moves from DEFERRED.md to this
file's relevant section:

```bash
railway logs --service the_counselor | grep -E "DEFERRED_TRIGGER|gate_event|email_noop"
```

Most-likely next trigger: `trial_day_7_email` (first user enters a 14-day
trial). When it fires, the corresponding email template moves out of
DEFERRED.md.

---

## Discipline notes

**Why one drift = one decision = one deploy.**
A single big ALTER transaction couples N independent risks. If the
timestamp-tz conversion (#3, #4) has a bug — and it has the most
surface area — it rolls back the safe varchar widening (#2) too. Each
fix wants its own commit + test + production deploy so blame is
isolated when something unexpected happens. The exception is items #8
and #9 (pure model edits, no DB touch) which can ship together; they
trivially can't fail in a way that requires rolling back the other.

**Why this doc exists at all.**
WORK_LOG.md describes "what we're doing now"; DEFERRED.md catalogs the
cut-from-stage items gated on traffic; KNOWN_ISSUES.md is the
post-mortem ledger. This doc is the catch-all for everything else that's
outstanding — schema drift, env vars, branch cleanup, pending
decisions — so it's never "where did I file that again?"

**How to grow this doc.**
When a new item surfaces in a session and isn't immediately actioned:
add a row here, link any context, optionally open a GitHub issue. When
the item ships: delete the row. The doc should always answer "what's
the open list?" in under a minute of scanning.
