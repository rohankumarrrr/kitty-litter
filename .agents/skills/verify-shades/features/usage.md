# Usage

The page that says what's left on each plan and what your use would cost at API prices. It opens from **Usage** in the account menu at the foot of the strip, which shows how much of Claude's week is left beside it, and takes the page like Routines. **Limits** has a card for every provider T3 checks, each window with its meter, the tick where its time has got to, and a projection. **At API prices** has the range (This week, 5 weeks, This month), Cost or Tokens, the total with what caching saved and the period before, a bar chart whose bar shows its exact numbers when pointed at or clicked, and rows by model, provider and record folder, where a model or provider row filters the page.

## Sub-features

- `usage-limits` draws each provider's windows with used, what's left, the reset, a projection labelled as one, banked resets, and a provider T3 couldn't check.
- `usage-cost` adds up the demo's made-up summary by limit week, five weeks and month, with tokens that have no API price shown as unpriced and never as $0.
- `usage-filter` narrows everything to one model or provider, and **Show all** clears it.
- `usage-light` asks T3 for the last scan first, then a fresh one, only while the page is open.

## How to get to it (user POV)

- Open The Kitty Litter, click your picture at the foot of the strip, and choose **Usage**.

## Driving it with the demo

Journey: `journeys/usage.txt`. `sidebar Usage` presses the menu row. With the page open, `usage week|weeks|month|cost|tokens` picks a range or measure, `usage bar <n>` picks a bar, `usage pick <key>` presses a model or provider row by its key, and `usage all` presses **Show all**. Each prints the page's range, measure, filter, bar count and the shown bar's line. The window is made 1200 by 2700 so one picture holds the whole page.

- `1-week/channels.png` shows the three provider cards, then This week and Cost picked, the total, the unpriced line in yellow, seven bars with the current one white, and the rows.
- `4-month-sonnet/channels.png` shows This month with 31 bars, only Sonnet's cost, its row tinted, **Show all**, and the note that one folder holds every Claude Code session.
- The last lines are `front another app` and every window `seen=no`.

`perf usage` times opening the page, switching range, filtering and showing a bar, against the 100 ms and 8.3 ms budgets.

## On the phone

Journey: `journeys/phone-usage.txt`. It turns the phone page on and pairs it, opens the Mac's Usage page so the board is read, then opens the phone at home and at `usage`, and picks This month with a tap and scrolls to the total.

- `1-home/phone.png` shows **Usage** on the Kittens list with Claude's week left.
- `2-usage/phone.png` shows the provider cards with meters, ticks and projections.
- `3-month/phone.png` shows the month's total, savings and last month, the unpriced line in yellow, 31 bars with today lit, and rows by model and provider where an unpriced one says so instead of $0.
