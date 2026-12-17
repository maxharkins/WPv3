# Asynchronous Z through ScanImage

WayPoint uses `WPZController` for scan Z and manual Z jogging. ScanImage owns
the mapped Z motor, sample-coordinate transforms and controller connection.
The XY VirtualStage remains XY-only.

## Scan execution

A layer move is dispatched with
`motors.moveSampleNoQuery([NaN NaN target],true)` (or `moveSample` when the
fast method is unavailable). XY and Z are dispatched together; both arrivals
are verified before large plotting/buffer operations. After upload, the
pre-output callback verifies the specific move/session and unchanged sample-coordinate frame, and
requires fresh sample Z within 0.1 um of the target. The output clock cannot
start before that callback succeeds. During playback, cancellation, reported
controller faults, unexpected motion and actual connection loss still stop
output. Sample-age checks run at exposure boundaries rather than aborting a
finite waveform because MATLAB serviced a callback late. Cancel, scan failure
and window close stop outstanding Z motion.

Manual Z jogs submit asynchronously through the same coordinator. They do
not wait for physical travel to finish before returning to the UI.

## Adapter and worker

`+waypointz/Scientifica.m` is the ScanImage resource adapter.
`wpZWorker.ps1` owns the serial port in a child process. The worker preserves
the controller's configured speed/acceleration, checks its envelope and
limits, polls status/position, and reports verified completion after the
configured settling period. An uncertain absolute move is never retried.

Protocol version 3 correlates sample/stop requests and includes worker request
receive and position-query start times. The adapter bounds sample age using
the local request-send clock plus worker processing time. Time buffered in
the pipe remains part of sample age; receipt never resets old data to fresh.
Unsolicited startup coordinates have unknown age until a correlated sample
arrives. Watchdogs run on explicit service calls as well as the 20 ms timer.
The worker also produces idle telemetry independently, scheduling the next
poll 50 ms after each status/position query completes. MATLAB or NI/UI stalls
therefore do not stop measurement production. Serial round-trip time adds
to that cadence. Correlated requests establish a conservative worker-clock
offset bound for streamed samples; the bound expires after 3 seconds and
includes millisecond timestamp quantization plus a 1 ms/s drift margin.
Buffered samples retain their measurement age. Both the adapter class and
worker must be reloaded together for protocol version 3.
Terminal faults clear pending requests and retain the original fault. The
worker reports whether a failed move was not dispatched, was stopped, or has
an unconfirmed motion outcome; only confirmed outcomes suppress a stop wait.
A limit-state mismatch remains a blocking fault and is never adopted as a
new baseline automatically.

`WPZController.begin` returns a session/move/frame token. `await` services the
caller while waiting, refreshes stale feedback and checks target position.
A stopped, superseded or previous-session token cannot authorize exposure.

## Loading this version

Restart ScanImage after changing these class files. Put this repository's
`movement/zfast` directory on the MATLAB path before ScanImage starts so its
MDF can resolve `waypointz.Scientifica`. Existing live objects cannot acquire
the new methods by replacing files. No changes to `SIEnv.m` are required here.

Set `WAYPOINT_Z_CONFIG` to the existing commissioned worker configuration.
Hardware mode requires COM8, the exact verified controller firmware version,
raw-step envelope (`minSteps`, `maxSteps`, `maxMoveSteps`), `settleMs` and
`idleLimitReply`. Do not use simulator bounds for hardware. The ScanImage MDF
must retain the rig's Z motor axis mapping, sign/scale and zeroed sample frame.
The installed Sandbox Motors class already contains the two conditional
WayPoint adapter rethrows in `moveAxes`; those must remain in place so driver
failures reach the scan coordinator. The adapter checks for them in hardware
mode. Do not create a second connection to the Z controller.

## Compatibility functions

`getZaxis_fast`, `moveZaxis_fast` and `waitZaxis_fast` remain wrappers for
existing scripts. WayPoint UI/scans no longer depend on them. Reads validate
freshness even when the legacy `Query` option is false. Moves use the sample
frame only; raw-axis moves must be issued explicitly through ScanImage.
`moveZaxis_fast(...,'Blocking',false,'QueryAfter',false)` returns a `Token`
and `Controller`; use `out.Controller.await(out.Token,service)` to verify that
specific move. A requested final readback waits for completion.
`PollInterval` is accepted for source compatibility; adapter polling controls
the actual cadence. The legacy wait verifies the currently submitted move;
scan exposure authorization always uses the dispatch token.

## Verification

`testZWorker.ps1` exercises the worker simulator only.
`testScanImageZAdapter(scanImageRoot)` uses the actual ScanImage base classes
with the simulator worker and includes delayed-pipe freshness regression.
That regression blocks MATLAB for 800 ms, verifies the buffered completion
remains old, and checks that independently produced, newer idle telemetry
arrives without a MATLAB polling timer.
`testAsyncZController`, `testMaskedPlayback`, `testStageIntegration` and
`testStageUI` test cancellation, tokens, frame changes, stale/incorrect Z and
the upload -> Z verification -> task-start ordering without hardware.

Simulator timing is not a measurement of real travel or optical settling.
Verify real dispatch latency, readback age, stop behavior, and settled focus
with the beam disabled before exposure.

### Failure messages

Z response, fresh-position, arrival and stop deadline errors name the function
and report elapsed time versus the applied limit. Sample/stop/move response
watchdogs report each expired request separately. Position checks report error
versus tolerance; busy/completion checks report observed and required state or
command IDs and identify themselves as state checks without a timeout. Worker
serial and motion deadlines include the elapsed milliseconds and budget.
Restart ScanImage to reload the adapter and its Z worker after updating.

WayPoint scan-layer moves and manual Z jogs use `moveZaxis_fast` as their public
motion entry point with `Blocking=false`. Its optional `Controller` argument
reuses the window's coordinator so returned tokens, arrival checks and stops
refer to the same command. `ServiceFcn` keeps cancellation and XY servicing
active during prerequisite reads and optional blocking waits. The acquisition setting below controls scan arrival gates.

### Acquisition open loop

Settings > Ablation layer transitions > **Stream small Z steps asynchronously**
defaults off. When enabled, small within-tile Z steps dispatch absolute targets with
`Blocking=false`, `QueryBefore=false`, `QueryAfter=false` and
`AssumePosition=true`. Readback is monitored during buffered output, without
arrival/freshness waits between these layers. The independent worker continues
its motion, limits, deadlines and position telemetry during travel.

Small-step dispatch happens after the preceding waveform finishes, while a
beam-off null buffer plays. The next waveform is queued only after dispatch
returns. Remaining queued dark samples add to the gap; physical arrival is
not awaited. Tasks and their sample clock continue across these transitions.

Tile changes, larger Z gaps and resume are beam-off boundaries. The coordinator
reads Z for the travel guard, dispatches XY/Z together where applicable, waits
for the matching verified XY result and Z arrival, then starts the next output
segment. It retains NI tasks across these boundaries. Disable streaming for
fully verified per-layer execution. Native imaging mosaics always wait for XY
positioning before their ScanImage GRAB. Manual moves stay closed loop.

The fast helper again honors optional queries, uses cached positions when queries
are disabled, suppresses unchanged idle targets, and supports raw axes-frame
moves. Blocking mode waits for completion; nonblocking mode returns a token
without an arrival wait. Explicit worker faults still stop acquisition.

Acquisition requests use a FIFO of at most 128 pending moves in each worker.
Stop, cancellation, disconnect, worker failure or lease expiry discards queued
XY moves; Z stop flushes queued moves. The adapter tracks superseded acquisition
IDs so earlier queued completions cannot complete a later command. The MATLAB Z
response watchdog allows the bounded queue's cumulative motion budget; each
worker move still has its own 10-second deadline. Exposure can precede motion
completion and recorded target coordinates are commanded, not verified positions.

Pause stops streaming, blanks the beam and stops outstanding Z motion. NI task
objects are retained. Resume positions the interrupted layer with the beam OFF,
then continues its remaining samples instead of replaying the exposed prefix.
Acquisition cleanup stops remaining motion and clears the tasks.
