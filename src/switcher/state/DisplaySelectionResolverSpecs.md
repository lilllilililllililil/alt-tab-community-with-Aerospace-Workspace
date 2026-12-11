# Display selection

Two display policies resolve to a display UUID rather than a live `NSScreen`: Specific Screen (a persisted
choice) and Screen With Latest Activity (the display of the user's latest action). UUIDs survive display
reordering and resolution changes, unlike `NSScreen.screens` indices.

## Behavior

- The Active, Mouse, and Menu Bar display policies are unchanged, and Active remains the default.
- Specific Screen uses the persisted UUID whenever that display is connected.
- Screen With Latest Activity uses the display of the latest click in another app, or of the latest window that
  got focus (keyboard switching counts). A focus change less than `clickPrecedence` (1s) after a click does not
  override the click: clicking the desktop activates Finder, whose key window can be on another display.
- If the resolved display is missing or nothing was recorded yet, AltTab uses the active display. If that fallback
  cannot be resolved, it uses the first connected display.
- Reconnecting a selected display restores it automatically. With no connected displays, resolution returns nil.

## Tests

- **testConnectedSelectionWins** — a connected selected UUID overrides the fallback.
- **testDisconnectedSelectionUsesConnectedFallback** — a missing selection uses the connected active display.
- **testUnavailableFallbackUsesFirstConnectedDisplay** — a stale fallback safely uses the first connected display.
- **testNoConnectedDisplayReturnsNil** — an empty display list cannot produce a selection.
- **testNothingRecordedUsesActiveDisplay** — with no recorded activity, the active display is used.
- **testFocusRightAfterClickIsNotActivity** — a focus change caused by a click does not move the display.
- **testFocusLongAfterClickIsActivity** — a keyboard focus change long after the last click moves the display.
