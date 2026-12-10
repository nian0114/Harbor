# macOS terminal resize safety

## Symptom and reproduction

A prompt such as `nian@NianMacBook ~ %` can leave a vertical prefix even
though the pane is currently wide. `TerminalView` used its rendering grid
directly for session sizing: an unmeasured or collapsed frame was clamped to
one row and one column and immediately sent to `hb_session_resize`.

The failure was reproduced in an isolated local session: zero-width/height
frames changed the actual backend grid to one column/row. A normal-sized
`Workspace` also published one-cell intermediate dimensions while creating
and splitting panes. Whether shell output arrives before the final resize
explains the intermittent symptom. Existing physical rows are not reflowed
when the width returns, so the malformed old prefix can remain visible.
The screenshot alone does not identify which layout operation triggered it.

## Sizing contract

- Rendering may still use a one-cell placeholder. Session sizing requires
  finite bounds containing at least one complete cell after padding.
- Frame and font changes publish the current grid on the next main queue
  turn, coalescing synchronous intermediate layouts. Invalid measurements
  preserve the backend size.
- Observer and session replacement resynchronize the current grid. Queued
  work uses the current observer, rather than retaining an obsolete callback.
- Local, SSH (including quick connection), and serial startup use the measured
  grid, the last valid measurement, or 24×80 if no measurement exists yet.
- A genuine stable one-row/one-column viewport remains supported. Core PTY
  sizing and terminal history are unchanged; existing wrapped history is not
  rewritten by this fix.

## Verification

`TerminalResizeSafetyTests` covers invalid measurements with a real session,
prompt preservation, horizontal/vertical workspace rebuilds and pane
transfers, coalescing versus a stable 1×1 viewport, startup fallback, observer
replacement, and replacement sessions without another frame change.

The focused macOS run passed 43 tests in 12 suites, including resize origin,
real PTY `stty`, preferences, grid alignment, SSH reconnect, workspace layout,
docking, removal, presets, structural ratios, and appearance preview. Preview
and font fixtures wait for the deferred size notification before checking
their results. Internationalization checks also passed. This was not a full
repository test run or a live remote SSH/physical serial verification.
