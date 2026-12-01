# Resume an interrupted line scan

**Resume scan** appears beside **Clear** in the arbitrary line scan controls.
It becomes available after a recoverable positioning/telemetry failure or a
cancellation at a confirmed waveform boundary. A new run stores progress
after every waveform returns successfully, before processing UI callbacks.

Clicking Resume blanks the beam, requests an XY stop, waits for fresh idle
telemetry, repositions to the pending tile, and verifies zeroed sample Z.
Normal position, limit, bounds, and move-distance checks still apply. Completed
tiles, layers, and waveforms within a partly completed layer are skipped.
The original tile order, selected Z range and traversal direction are retained.
The run ID and log history continue across resume attempts.

An exception during an exposure waveform makes its delivered dose uncertain.
In that case the button reads **Resume blocked** and its tooltip explains why;
it does not guess completion, replay the waveform, or silently skip it.
Unknown errors and hardware limit failures also remain blocked. Ordinary
informational warnings do not require a restart. Failed Z moves and playback
errors now stop the run rather than silently proceeding to later layers.

Resume requires the same prepared scan paths, stage order, mask position,
Z selection, traversal direction and exposure recipe. Replanning discards the
old checkpoint. A changed controller session or hardware-unit configuration
also blocks automatic resume. Keep the coordinate reference unchanged.
**Start Line Scan** starts a new run from the beginning;
**Resume scan** continues the interrupted run. The existing Pause control still
handles a running scan paused between finite waveforms.

Checkpoints are session-local and only exist for scans started with this
version. A failure that happened before checkpoint support was installed, a
closed app, or a MATLAB crash cannot be resumed automatically. Run logs include
the checkpoint summary for diagnosis; they are not automatically imported as
permission to replay an uncertain exposure.

For an already-open WP window, install the runtime button without restarting:

```matlab
clear startScanMapping handleStartLineScans
setupLineScanResumeUI(hWP);
```

Use this after the previous run has stopped. New scans will then checkpoint.
The command-line equivalent of the button is
`handleStartLineScans(hWP,'resume')`.

Validation uses the real scan loop, button callbacks and checkpoint code with
fake stages/motors and an explicitly verified mock waveform adapter. Tests
exercise XY recovery, single and multiple waveforms, cancellation, selected
descending Z slices, recipe changes, uncertain exposure rejection, beam-off
motion, and preservation of the original run ID. No hardware is commanded.
