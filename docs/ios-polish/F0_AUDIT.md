# Slice F0 — iOS polish audit

**Asked:** Jimmy, 2026-12-06: "let's leverage uiuxpromax skill to polish the overall UI/UX interface as well".
**Plan:** `docs/REVAMP_PLAN.md` §6, Slice F (on `claude/docs/revamp-plan`), R39–R44.
**Built from:** `origin/main` at 30cc8cf, on the iPhone 17e simulator (iOS 26), `-demo` data, 2026-12-06.

Every screen in scope was captured three ways: light, dark, and the largest
accessibility text size (AX5, `accessibility-extra-extra-extra-large`). The
pictures are in [`f0/`](f0/), one strip per screen.

## How each finding was measured

- **Contrast** was read from the screenshots, not guessed: for each piece of
  text, the most common pixel in its box is the background and the pixel
  furthest from it in luminance is the ink, and the WCAG ratio is computed
  from those two. The theme's own hex values were checked the same way
  (`Design/Theme.swift`).
- **Touch targets** come from the frames in the code (file and line given).
- **Truncation, overlap and jumps** are what the screenshots show.
- **Inline colours, sizes and radii** come from a scan of the in-scope views.
- **The skill** (`.claude/skills/ui-ux-pro-max`) supplied the rules. A finding
  cites its rule as `ux#N` (`data/ux-guidelines.csv`) or `swiftui#N`
  (`data/stacks/swiftui.csv`). Its web-only rules (hover, cursor, viewport,
  z-index) were left out under R42. Its `--design-system` answer suggested a
  landing page in cyan and green with IBM Plex. That is a web-marketing answer
  and conflicts with "keep the existing layout", so it was not used.

**Not checked here:** a live VoiceOver pass. The code shows a label on every
icon-only button and chart I found, and each F row will run VoiceOver on its
own screens. Also not checked: Reduce Motion on the device (the code reads it
nowhere; see K11), a real account and a real broker.

## Screens as they are today

| Screen | Strip |
|---|---|
| Today, top | [01](f0/01-today-top.jpg) |
| Today, treemap before and after a refresh | [01b](f0/01b-treemap-refresh.jpg) |
| Today, Your stocks and Prices you care about | [02](f0/02-today-mid.jpg) |
| Today, Where money moved | [03](f0/03-today-bottom.jpg) |
| Sector sheet (tap a sector) | [03b](f0/03b-sector-sheet.jpg) |
| Market today panel (1D) | [04](f0/04-panel.jpg) |
| Market today search sheet | [05](f0/05-market-search.jpg) |
| Add a stock | [06](f0/06-add-stock.jpg) |
| Add a price you care about, then the price step | [07](f0/07-add-watched-price.jpg), [07b](f0/07b-add-watched-price-level.jpg) |
| Company page, top (Financials) | [08](f0/08-company-top.jpg) |
| Company page, Financials rows | [09](f0/09-company-financials-mid.jpg) |
| Company page, More | [10](f0/10-company-more.jpg) |
| News & sentiment (loading, then loaded) | [11a](f0/11a-news-loading.jpg), [11](f0/11-news-sentiment.jpg) |
| Supply chain | [12](f0/12-supply-chain.jpg) |
| Company page, Price | [13](f0/13-company-price-top.jpg), [14](f0/14-company-price-mid.jpg) |
| Consider a trade | [15](f0/15-consider-trade-top.jpg) |
| Plans | [17](f0/17-plans.jpg) |
| A saved trade | [18](f0/18-plan-detail.jpg) |
| Ask, empty and answered | [19](f0/19-ask-empty.jpg), [20](f0/20-ask-answer.jpg) |
| Account | [21](f0/21-account.jpg) |
| Brokerage | [22](f0/22-brokerage.jpg) |
| Today, signed out, server unreachable | [23](f0/23-today-signed-out-offline.jpg) |
| Sign in, Create account | [24](f0/24-sign-in.jpg), [25](f0/25-create-account.jpg) |

## Kind 1 — measurable defects (fixed without asking, in F1–F3)

Each finding is listed under the row that fixes it. Several start in
`LivermoreUI/Design`; those are fixed once, in F1, and every later row inherits
the fix.

### Fixed once in Design (F1)

**K1. System grey text fails contrast in light mode.** Wherever text takes
the system's own grey, it measures **3.29–3.44 : 1**, against the 4.5 needed.
That covers `.secondary`, List section headers and footers, and Swift Charts
axis labels. The app's own `inkSecondary` measures 5.2–5.5 in the same places,
and dark mode passes (6.3).

| Where | Ratio |
|---|---|
| "Market today" and every Today section header | 3.36 |
| "Closing prices, Fri, Dec 4" and every Today footer | 3.36 |
| Panel chart axis "7,400" | 3.44 |
| News & sentiment second paragraph, "Strong Positive Catalyst" | 3.44 |
| Supply chain values ("Mature") | 3.44 |
| Plans footer, Account helper text, Sign in footnote | 3.36 |
| "Or search for a company or ticker." (Add sheets) | 3.29 |

*Rule:* ux#36 Color Contrast, and the skill's "muted text light: slate-600
minimum".
*Fix:* `inkSecondary` for headers, footers, axis labels and every `.secondary`
in scope. There are 19 `.secondary`/`.tertiary` uses, listed by file in the PR.

**K2. Caution colour is unreadable as text in light mode.** `Color.caution`
light (`#C37F00`) measures **3.12** on the page and **2.76** on its own tint.
That is the "Sample data — not a real account" line on Plans, a saved trade,
Account and Brokerage.
*Rule:* ux#36.
*Fix:* `#8F5C00` for light (5.37 on the page, 4.56 on its tint). Dark stays
`#F5AE39` (8.4).

**K3. White on Livermore blue fails in dark mode: 3.29 : 1.** This covers
every filled control: "Consider a trade", "Trade now", "Sign in", the selected
Financials/Price segment and selected range chips. `Color.brand` dark
(`#3B8EF5`) is right for blue *text* on dark (5.9) but too light to put white
text on.
*Rule:* ux#36.
*Fix:* one new token, `brandFill` (`#0063D7` light, `#1F6CD6` dark: white text
5.03), used only under white text.

**K4. The green change pill sits just under the line: 4.44 : 1** (gain on its
12% tint, light).
*Rule:* ux#36.
*Fix:* the tint at 10% (4.59). Red is 4.80 and passes.

**K5. A disabled primary button looks enabled in dark mode.** "Sign in", with
nothing typed, is white text on a mid-grey button. In light it is 1.83 : 1,
which is pale but still reads as off. In dark it looks like any other button.
*Rule:* ux#31 Disabled States.
*Fix:* disabled = `well` fill with `inkSecondary` text, in both modes
(`Components.swift:348`).

**K6. Hero numbers do not follow the text size.** `Font.hero` is a fixed
40 pt (`Theme.swift:91`). At AX5 the company's price ends up smaller than its
own change pill. Six other fixed sizes do the same:
- the payoff numbers, `ConsiderTradeView.swift:334`, `:342`;
- a chart axis at 9 pt, `FilingsSection.swift:297`;
- the pill and tag arrows, `Components.swift:104`, `:130`;
- the score ring, `Components.swift:198`.

*Rule:* swiftui#43 Support Dynamic Type.
*Fix:* sizes relative to a text style (`@ScaledMetric`, or a text style with
weight), capped where a bar must stay on screen (K7).

**K11. Reduce Motion is read nowhere** (0 references). These animate
regardless:
- the skeleton's endless pulse, `Components.swift:398`;
- the panel opening and closing, `MarketTodayViews.swift:28`, `:57`;
- scroll-to jumps, `ConsiderTradeView.swift:130`, `AskView.swift:39`;
- the Watch toast sliding in, `ConsiderTradeView.swift:141`.

*Rule:* swiftui#35, ux#9 Reduced Motion.
*Fix:* read `accessibilityReduceMotion`; no pulse and no motion when it is on.

**K12. Dark mode mixes three card colours on one page background.** Today's
List cards are system `#1C1C1E`. Sheet and Account rows are `#2C2C2E`. Company
cards are the app's `surface`, `#0F171C`. All of them sit on the app's
`canvas`, `#090E11`. Brokerage shows two of the three on the same screen
([22](f0/22-brokerage.jpg)). News & sentiment loads on plain system white or
black, then switches to the app's canvas ([11a](f0/11a-news-loading.jpg)).
*Rule:* the skill's consistency rule ("use same style across all pages").
*Fix:* `listRowBackground(Color.surface)` on in-scope Lists, sheets on
`canvas`, and the loading view on `screenBackground()`. No new colour.

**K13. The same control is drawn four ways.** The chart range picker looks
different on each screen:

| Screen | How it looks | Hit height |
|---|---|---|
| Market panel | bare text, blue circle | 28 pt (`MarketPanelView.swift:157`) |
| Company Price | capsule track | 32 pt (`CompanyView.swift:568`) |
| Consider a trade, History | separate tiles | 34 pt (`ConsiderTradeView.swift:674`) |
| Trend model | system segmented control | — |

Corner radii are also scattered: in-scope views use 13 literal values
(1, 2, 3, 4, 6, 7, 8, 10, 11, 12, 14, 16, 18) against the two in `Metrics`.
*Rule:* swiftui#16 "spacing and padding consistently", the skill's
consistency rule, and ux#22 for the heights.
*Fix:* one `RangePicker` in `Components.swift`, in the company page's style
(the most used), with a 44 pt hit area. Radii named in `Metrics` (card,
tile, control, chip). The Trend model's control picks a horizon, not a chart
range, so it stays a system segmented control.

**K14. Colours written inline.** The Consider a trade payoff card defines its
own palette (`ConsiderTradeView.swift:317–320`, `:360`, `:363`, `:421`). The
values pass contrast (9–13 : 1) but live outside `Design`.
*Rule:* the plan's own kind-1 list.
*Fix:* move them into `Theme.swift` as a named "ink on dark card" set. Values
unchanged. (The `.white` uses elsewhere are text on a blue fill and go with
K3.)

### F1 — Today, the search sheet, the trend panel, the Add sheets

| # | Finding | Measured / seen | Rule | Fix |
|---|---|---|---|---|
| T1 | Touch targets under 44 pt: panel range chips (28 pt); the ⓘ buttons next to section headers (about 22 pt: `TodayViews.swift:96`, `:224`, `MarketPanelView.swift:94`); "Edit", "Add", "Close" as bare text in headers (about 22 pt tall) | code frames, screenshots | ux#22 | Hit area to 44 pt with `contentShape`, same look |
| T2 | At AX5, the Market today cards truncate the name and the number ("S&P…", "7,29…") and the change wraps inside its pill ("1.4 / 7%") | [01](f0/01-today-top.jpg) | swiftui#43, ux#84 | At accessibility sizes, the card grows taller and wider rather than truncating; the number never truncates |
| T3 | At AX5, the panel's "Close" wraps to "Clos / e"; the panel title crowds the ⓘ | [04](f0/04-panel.jpg) | ux#84 | Header stacks vertically at accessibility sizes |
| T4 | At AX5, sector rows wrap the percentage one character per line ("+ / 0. / 4 / %"); in the sector sheet the week dates break inside words ("No / v 2") | [02](f0/02-today-mid.jpg), [03b](f0/03b-sector-sheet.jpg) | ux#84 | Value under the name at accessibility sizes; week labels as "Nov 2" on one line, or numeric |
| T5 | At AX5, the change pill in Prices you care about rows wraps ("2.1 / 7%") | [02](f0/02-today-mid.jpg) | ux#84 | As T2 |
| T6 | **The treemap re-lays out after a refresh, and small tiles lose figures.** On the first layout (MSFT/TSLA across the top) AAPL and AMZN show ticker and move but not their "× a normal day" line. After "Checked" updates, the same eight stocks re-lay out (MSFT/NVDA/GOOGL across the top) and AAPL and AMZN show their ticker only, with no move. The planning session's simulator, with seven stocks, shows AAPL with no move either | [01b](f0/01b-treemap-refresh.jpg) (main build, 5:15 vs 5:18) | ux#19 Content Jumping; R35 (every number visible) | Trace first (what changes the weights on refresh). Then keep the order stable across a refresh, and make every tile's move reachable (see ruling 6). A change to the sizing rule itself goes to Jimmy (P-c) |
| T7 | Where money moved: the five weekly squares tell money in/out by colour alone; light-mode pale squares are nearly invisible on white (about 1.2 : 1) | [03](f0/03-today-bottom.jpg) | ux#37 Color Only; R44 | A mark in each square (▲/▼ or +/−) alongside the colour; the faintest step raised to a visible minimum |
| T8 | Add a price you care about: once the search field is active, Cancel disappears and the sheet will not swipe away; the decimal pad has no Done; at AX5 the keypad covers "Add AAPL" | [07b](f0/07b-add-watched-price-level.jpg) | ux#88 User Freedom, ux#63 Mobile Keyboards | Keep Cancel visible; a Done key above the pad |
| T9 | At AX5 the Add-price sheet title truncates ("Add a price you care ab…") | [07](f0/07-add-watched-price.jpg) | ux#84 | Inline title wraps to two lines (no wording change) |
| T10 | Sheets use the system grouped colour (`#F2F2F7` / `#1C1C1E`) rather than the app's canvas | [05](f0/05-market-search.jpg), [06](f0/06-add-stock.jpg) | K12 | `screenBackground()` |

### F2 — Company page and Consider a trade

| # | Finding | Measured / seen | Rule | Fix |
|---|---|---|---|---|
| C1 | At AX5 the bottom bar ("Consider a trade") takes about a third of the screen, leaving a strip for content | [08](f0/08-company-top.jpg) | swiftui#43 | Bar text capped at `accessibility2`, so the content keeps the screen |
| C2 | At AX5 the signal rows break inside words ("again / st the 20- / day avera / ge", "-10. / 1%") | [14](f0/14-company-price-mid.jpg) | ux#84 | Value under the title at accessibility sizes |
| C3 | Compare chips about 30 pt tall (screenshot); Price range chips 32 pt; the Short-term / Long-term switch 32 pt (`HorizonSignals.swift:124`) | code, [10](f0/10-company-more.jpg) | ux#22 | 44 pt hit area (K13 covers the range chips) |
| C4 | News & sentiment and Supply chain secondary text at 3.44 | K1 | ux#36 | K1 |
| C5 | Consider a trade at AX5: "Wat / ch", "Trad / e now", payoff card truncates ("If the targe…", "1.00% o…") | [15](f0/15-consider-trade-top.jpg) | ux#84 | Bar capped as C1; payoff card stacks its two halves at accessibility sizes |
| C6 | Stepper buttons 38 pt (`ConsiderTradeView.swift:481`), History chips 34 pt | code | ux#22 | 44 pt |
| C7 | White on blue in dark on "Trade now", the Financials/Price segment | K3 | ux#36 | K3 |

### F3 — Plans, Ask, Account and sign-in

| # | Finding | Measured / seen | Rule | Fix |
|---|---|---|---|---|
| P1 | At AX5 the Plans row icon overlaps the ticker ("NVDA" under the binoculars) | [17](f0/17-plans.jpg) | ux#84 | Icon above the text at accessibility sizes |
| P2 | "Sample data" line at 2.76–3.12 | K2 | ux#36 | K2 |
| A1 | Ask send button: a `.title` glyph, about 28 pt, with no larger hit area (`AskView.swift:113`); answer-source links (↗) about 16 pt | code, [20](f0/20-ask-answer.jpg) | ux#22 | 44 pt hit areas |
| A2 | At AX5 the privacy note fills the whole screen and pushes the conversation off it | [19](f0/19-ask-empty.jpg), [20](f0/20-ask-answer.jpg) | ux#84 | The note scrolls with the conversation instead of sitting above it (same words) |
| S1 | **Sign in: the subtitle's second line is clipped at the default size**: the descender of "your" is cut off. The Section row clips it (`SignInView.swift:111`, and the comment at :114 "zero row insets put the text on the clip edge") | [24](f0/24-sign-in.jpg) | ux#84 | Bottom padding inside the row |
| S2 | At AX5 the logo's symbol outgrows its fixed 52 pt tile and draws a white block over the corner (`SignInView.swift:106–109`) | [24](f0/24-sign-in.jpg) | swiftui#43 | Symbol size fixed to the tile (it is a logo, not text) |
| S3 | Fields are labelled only by their placeholder (1.72 : 1), and the placeholder disappears once you type | [24](f0/24-sign-in.jpg), [25](f0/25-create-account.jpg) | ux#54 Input Labels, ux#43 | A small visible label per field. This adds text above each field, so it **needs the planning session's OK that it fits R40** ("unclear control label"); otherwise it moves to proposals |
| S4 | Disabled "Sign in" looks enabled in dark | K5 | ux#31 | K5 |
| S5 | Eye button 28 pt (`PasswordChecklist.swift:31`) | code | ux#22 | 44 pt |
| AC1 | At AX5 Account truncates the name and email ("Sample…", "demo@ex…") and hyphenates "Broker-age" | [21](f0/21-account.jpg) | ux#84 | Wrap, no truncation of the email |
| AC2 | Brokerage and Account rows on `#2C2C2E` beside `surface` cards in dark | [22](f0/22-brokerage.jpg) | K12 | K12 |

## Kind 2 — one proposed direction: "Ledger"

**The idea:** the same screens, with quieter chrome, so the numbers lead. No
layout change, no new section, no new colour; four moves, all made through
existing tokens:

1. **Section headers become bylines.** Small capitals, tracked, in
   `inkSecondary`: the treatment CLAUDE.md already calls canonical for dates
   and categories, and the one the company page already uses ("FISCAL 2026,
   BY SEGMENT"). Today and the company page then read as one app.
2. **A change is coloured text with its arrow, without the tinted capsule.**
   "▼ 1.47%" in loss red. The ▲/▼ stay (R44). This takes weight off rows full
   of pills. As a side effect, the change no longer wraps inside a capsule at
   large text sizes (see the AX strips below).
3. **Every card sits on the app's own surface.** In dark mode, Today's cards
   move from system grey to Livermore's dark navy, so Today and the company
   page match. (This is also K12, so F1 does it whatever Jimmy picks.)
4. **One chart style.** The market panel gets the soft area fill under its
   line that the company chart already has, with a 2 pt line.

| Screen | Now vs proposed, light and dark | Largest text |
|---|---|---|
| Today | ![](f0/direction-today.jpg) | [strip](f0/direction-today-ax.jpg) |
| Trend panel | ![](f0/direction-panel.jpg) | [strip](f0/direction-panel-ax.jpg) |
| Company page | ![](f0/direction-company.jpg) | [strip](f0/direction-company-ax.jpg) |

Built on a local branch, `claude/spike/ios-polish-ledger` (commit 4cf7ce7, 11
lines in 5 files, not pushed, not for merge), only to take these pictures. If
Jimmy picks it, F4 applies it through `LivermoreUI/Design` across the app, with
its own before/after. If he wants something else, the next round is one more
direction on the same three screens.

## Proposals for Jimmy (need content or a meaning change, so not built)

- **P-a. Two spans in one row, unlabelled.** In Prices you care about, a row
  pairs the month's line with the day's change, so TSLA shows a green line
  next to a red "▼ 3.32%". Both colours are right; the row does not say which
  span each covers. A small "1M" by the line would fix it, but that is new
  text.
- **P-b. "−0.0%" in red.** Where money moved shows Consumer Disc. at "−0.0%"
  in loss red: a move of under 0.05% rounded to zero but keeping its sign and
  colour. Showing one more decimal, or "0.0%" in grey, changes how a number
  is shown (R40), so it needs a decision.
- **P-c. Treemap sizing.** If T6 traces to the rule that sizes the tiles
  (rather than to the refresh), changing that rule is a function change.
- **P-d. Visible labels on sign-in fields** (S3), if R40 is judged not to
  cover them.
- **P-e. Title Case from the backend.** "Improving Sentiment Candidate" and
  "Insufficient Evidence" arrive in Title Case from the API while the app is
  in sentence case. The fix is in `apps/api`, which is out of scope.

## What F1–F3 will not touch

Order of sections, navigation, `TwoTabsTests`, any number's value or meaning,
any method text, any request. Every PR lists each wording change (only T9, S3
if agreed, and none else are expected) and carries light, dark and AX5
before/after for each screen it touches.

## Planning session's rulings (2026-12-06)

1. **Go, as kind 1:** K1–K6, K11–K14, T1–T10, C1–C7, P1–P2, A1–A2, S1–S2,
   S4–S5, AC1–AC2.
2. **K4:** the fix must pass on every background the pill sits on. A 10% tint
   passes on white (4.59) but is 4.36 on the canvas, where the company page's
   price pill sits. Pick the value from the worst case and show the measured
   ratio per background in the PR.
3. **K13:** one RangePicker with a 44 pt hit area. The panel has nine ranges:
   show it at 390 pt wide and at AX5 with no label truncated. If nine don't fit
   in the capsule style, keep the panel's present look and unify only the hit
   area and the selected state.
4. **S3:** yes, in F3, under R40. A persistent label is a control label. Use
   the placeholders' present words exactly, add nothing else, list it in the PR.
5. **P-b ("−0.0%" in red):** yes, as kind 1, in F1. Sign, arrow and colour
   follow the number as displayed: a value that rounds to 0.0 shows "0.0%" in
   `inkSecondary` with no sign. Apply it in the shared percent formatting, with
   a unit test, and list it in the PR. The weekly squares keep their own
   colours.
6. **T6 / P-c:** trace first. A stable order across a refresh and room for
   every tile's move are kind 1. If a tile is too small for its move at a
   readable size, the move must still be reachable (R35), and the PR says how.
   A change to the sizing rule itself stays a proposal.
7. **P-a and P-e: not built.** P-a goes to Jimmy with the look; P-e goes on the
   issues list.
8. **T7:** go, but show it at the default size first. If five marks in small
   squares get noisy, say so and propose the lighter alternative (the faintest
   step raised, plus the VoiceOver value).

**F4 / Ledger:** the planning session is showing Jimmy the three pairs. Nothing
of the direction is applied before he answers, except move 3 (cards on
`surface`), which is K12 and goes in F1.
