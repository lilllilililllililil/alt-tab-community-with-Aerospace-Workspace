# AeroSpaceRefreshRules — Specs

## Summary

`AeroSpaceWorkspaceCards` keeps a copy of AeroSpace's window list. Refreshing it starts two short processes
(`aerospace list-windows` and `aerospace list-workspaces --focused`), so it should happen only when the answer
can have changed. This file holds the pure decisions; the module does the work.

## What refreshes the list

- **A window opens**: AeroSpace's own `window-detected` event. Measured on 0.22.2: the event comes 53–75 ms after
  the window opens and the window is listed by then; the module asks 150 ms after the event. The WindowServer's
  creation event is not used: it also fires for every menu, tooltip and popover, which AeroSpace doesn't list.
- **A window closes**: the WindowServer's destruction event, only for a window that is in the list. AeroSpace has
  no event for it. It drops the window within 36–69 ms; the module asks after 180 ms.
- **`aerospace subscribe` restarts**: one refresh, for the windows that opened while nothing was listening.
- The other sources (workspace change, Karabiner's notification, unlock, wake, the 60 s safety net) don't depend
  on these rules.

A change reported while a refresh is running gets one more refresh after it: the running one may have read the
list too early.

## Restarting the subscription

`aerospace subscribe` keeps running while AeroSpace is disabled, so sleeping is not a failure. When it ends by
itself, it is restarted after 2, 5, 15 and 30 s. The fifth failure in a row stops the restarts. An event resets
the count, and so does an AeroSpace launch. Unlocking the screen tries once more.

## Test scenarios

Mirrors `AeroSpaceRefreshRulesTests.swift` 1:1.

- **testClosingAListedWindowNeedsRefresh** — a closed window that AeroSpace listed, on any workspace, refreshes.
- **testClosingAMenuOrTooltipDoesNotNeedRefresh** — a closed window that AeroSpace never listed doesn't.
- **testNothingNeedsRefreshWhileAeroSpaceSleeps** — the list is empty while AeroSpace sleeps, so nothing does.
- **testRestartsStopAfterFiveFailuresInARow** — delays of 2, 5, 15 and 30 s, then no more restarts.
- **testAnEventStartsTheCountAgain** — a reset gives the full sequence again.
