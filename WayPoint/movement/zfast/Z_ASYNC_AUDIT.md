# Audit of main's asynchronous Z path

Scope: source comparison of local `main`, the current WayPoint branch and the
installed `ScanImage (Sandbox)` motor implementation. No hardware moves or
exposures were performed. Main's existing `testZWorker.ps1` was run against
its simulator configuration in an isolated temporary directory and passed.
The live adapter's timing and optical settling have not been measured.

## What main actually uses

`scanning/wpRunChannelPlan.m:282` dispatches a layer move through
`motors.moveSampleNoQuery([NaN NaN z],true)` when the WayPoint adapter is
present; otherwise it uses `moveSample`. It waits at the pre-exposure callback
(`:294`) using `rapidZ.moveWaitForFinish(11)`, calls `wpGetTrackedZ`, and checks
the zeroed sample Z against the target with a 0.1 um tolerance. Dispatch and
DAQ setup can overlap. Async does not increase the configured mechanical
speed or acceleration.

The adapter in `movement/zfast/+waypointz/Scientifica.m` owns one worker child
process and tracks one pending move ID. The worker owns the controller serial
port. It checks the requested raw Z against commissioned bounds, issues the
absolute move, and checks controller status (`S`), position (`POS`), limits and
settling before returning a matching completion. Polling is scheduled 10 ms
after each active-move check; serial round-trip time adds to that interval.
The worker rejects premature idle at the original position and never retries
an uncertain absolute move automatically. These are useful properties.

## Findings to address before reuse

### 1. Buffered position replies can be marked newly fresh

In `Scientifica.m:280-295`, `accept` assigns `tic` at receipt for position-bearing
messages without an outstanding sample timestamp. This includes `complete`
and `dispatched`. The worker publishes a monotonic `ms` value, but the adapter
does not use it for age validation. If MATLAB is busy generating/uploading a
waveform, a completion can sit in the pipe and then receive a new freshness
timestamp when drained. `requirePosition` accepts positions younger than
350 ms according to that timestamp, so this path can accept old measurements.
This is a confirmed source-level freshness defect, not proof of the cause of
every stale position seen on the instrument.

`queryPosition` itself (`:133`) only drains buffered replies and returns cached
`lastKnownPosition`; it does not request or require a fresh measurement.
`wpGetTrackedZ` improves on this by calling `requirePosition`, but inherits the
receipt-time defect above. A finite coordinate in ScanImage's transform is
therefore insufficient evidence of current position.

### 2. Cancellation and fault handling are not a single verified stop path

`moveWaitForFinish` (`:181`) waits using `pause(.005)` and has no cancellation
or service callback. Timeout requests stop and raises a fault, but the caller
does not get a verified stopped outcome from that wait. The scan sequencer
checks cancellation around exposures and layers; its cleanup blanks the beam.
The run failure path closes the DAQ task but does not explicitly stop and
verify an already-dispatched Z move. Cancellation can therefore leave Z moving
with the beam off, or be deferred until the blocking wait finishes.

The replacement should keep the beam off, service the XY transport and user
events while awaiting Z, and retain an explicit unknown/stop-unconfirmed state
until the adapter confirms stopping. Closing the UI must use the same path.

### 3. Watchdogs depend partly on MATLAB timer scheduling

Sample/stop/move response ages are checked in the adapter's 20 ms `tick`
callback. Long MATLAB work can delay that callback. `queryMoving` and
`queryPosition` drain replies but do not independently apply those watchdogs.
The worker's own move deadline provides an independent protection, but does
not make MATLAB's cached state timely. Deadlines and worker health should be
checked on explicit service/read/wait calls as well as timer callbacks.

### 4. Keep move completion separate from current-position freshness

The adapter tracks its pending move ID, which is good. However, the public
wait call has no move/session token and repeated waits consult shared
`LastResult`. The replacement should return a token from dispatch and require
the matching session/move completion at exposure time. A historical successful
completion must not serve as a new position sample or authorize a later run
after a worker restart, stop, frame change or external movement.

### 5. The current helper is incompatible with installed ScanImage

The retained legacy `zaxis_fast_readPosition` calls
`motors.queryPosition([false false true],true)`, while the installed
`Motors.queryPosition` accepts no additional arguments. The sample-frame move
helper calls `moveSampleZ`, which is absent from that installed class. Main's
scan workflow instead uses the supported `moveSampleNoQuery`/`moveSample`
methods. Copying the legacy helpers from main would retain the mismatch.

The installed Motors class already has the two conditional rethrows for
`waypointz.Scientifica` in `moveAxes`. Preserve those: otherwise ScanImage can
log a driver exception without propagating it to the scan coordinator.

### 6. Replacement must include the final playback boundary

This branch currently completes Z synchronously before building/uploading a
layer waveform. Merely changing the move call to async would lose the arrival
check. The masked playback needs a callback after upload and immediately
before hardware task start that verifies the matching Z completion, freshness,
sample-frame identity and target tolerance. Only then may the output clock
start. A stale read should request one correlated fresh Z sample while blanked,
rather than add redundant all-motor queries to every poll.

## Recommended direction

Keep ScanImage ownership and sample-coordinate transforms, the existing
controller worker architecture, async dispatch, raw-coordinate envelopes,
matched move IDs, stop-on-uncertain-command behavior and verified settling.
Treat the worker and adapter as a starting point requiring the fixes above,
not a drop-in replacement.

Replace WayPoint's legacy Z helpers and duplicate cached Z bookkeeping with
one adapter-facing interface: fresh read, async move returning a token,
serviceable wait/verify, and stop with verified acknowledgement. WayPoint's
XY VirtualStage must continue to own only XY.

Use correlated sample IDs and conservative sample-age bounds (or a validated
worker-clock mapping); preserve acquisition age while messages are buffered.
Timestamp position acquisition separately from reply receipt. Validate both
move completion and a sufficiently recent position immediately before output.
Keep the integer-sample beam timing compensation independent of Z completion.

Regression cases required before replacement: buffered/late completion, stale
sample after MATLAB callbacks stall, external movement after arrival, stop
during wait/upload, worker exit/restart, lost acknowledgement, wrong move ID,
zero-distance/repeated targets, coordinate zero changes, fault propagation,
and no waveform start before the correct Z arrival. Hardware measurements
must establish dispatch latency, actual travel/settle time and readback age;
the existing simulator's synthetic timing cannot establish those values.
