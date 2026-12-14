# ProScan II XY service

Standalone Windows C++17 process for Prior ProScan II serial control. WP connects
through persistent localhost TCP. The process exclusively owns COM5; MATLAB
does no serial I/O. Z remains on the existing ScanImage path.

## Build and run

From the WayPoint directory in PowerShell:

```powershell
./stage-service/build.ps1
./stage-service/start.ps1             # Read-only monitor, COM5/9600
```

To enable motion, stop the read-only instance while idle and start:

```powershell
./stage-service/start.ps1 -Motion
```

The launcher returns the PID and starts a hidden process. It does not move the
stage. The foreground executable supports Ctrl+C for controlled shutdown:

```powershell
./stage-service/build/proscan-service.exe --enable-motion --com COM5 --baud 9600
```

The build script uses an installed MSVC, MinGW, or Zig C++ compiler, or accepts
`-Compiler C:/path/to/zig.exe`. CMake is also supported. The executable has no
Python dependency. Build output and runtime logs are ignored by Git.

Restart WP after updating these files. WP connects to `127.0.0.1:49305`, reconnects
when the service returns, and reports unknown/stale XY while it is unavailable.
WP automatically launches a hidden motion-enabled service when the default endpoint
is absent. WP-launched services exit after five seconds without a client, once
controlled-stop handling and controller release finish; this also cleans up after
MATLAB exits. Client resets can reconnect during that grace period. Separately
launched services remain running. WP never takes ownership of the serial port. Existing
WP sessions must be closed first to release their old direct serial handle.
Right-click the stage position readout for **Stop XY stage**. This submits stop
from the callback without waiting for the display timer.
The same menu provides **Move XY to...** for absolute targets. The readout also
accepts edited absolute XY targets on Enter, including `(x,y)`. It uses
fixed-width general-format columns in a monospaced font and does not overwrite
text while the user is editing.

Manual arrow clicks retain only the newest pending jog, which expires after
500 ms. Stop, disconnect, and faults discard pending jogs. Scan readiness stays
strict; the display allows 1000 ms before marking telemetry stale. A dedicated
.NET worker owns all TCP reads/writes, ACKs and 0.5-second heartbeats. It never
calls MATLAB. Telemetry replaces a single immutable snapshot; command events
remain in a separate bounded queue until MATLAB consumes them. MATLAB reads
the current snapshot directly, even when its receive/display timers have been
stopped. All outbound requests share one native FIFO and increasing ID allocator.
Closing a client releases its worker/socket before its MATLAB timers.

The first stage connection builds `StageTransport.cs` into
`build/WayPoint.StageTransportV2.dll` with the Windows .NET Framework C# compiler,
then loads it with `NET.addAssembly`. No extra MATLAB toolbox or package is
required. V2 fixes a socket-readiness race: data arriving between `Available`
and `Poll` must not be interpreted as a peer closing the connection. The test
suite deterministically checks this timing window and genuine EOF handling.
V2 has a distinct namespace so it can coexist with an already-loaded V1 DLL.
While ScanImage and XY are idle, run `wpReconnectStageTransport` to discover
the current live app (even when a base-workspace `hWP` variable is stale) and reset
only the stage client and verify the corrected transport is active. No axes
are commanded and ScanImage is not restarted. Subsequent changes to an
already-loaded V2 assembly still require restarting MATLAB.
An explicit live app handle is optional. Missing/deleted ScanImage handles,
ambiguous apps and active scans produce actionable errors before reconnecting.

From MATLAB, once WP and the service are running:

```matlab
client = wpGetStageClient(hWP);
client.Latest                         % Controller configuration and cached state
id = client.moveRelative([100 0],100); % micrometres, 100 ms settling
state = wpWaitForStage(hWP,id);        % only at an acquisition boundary
wpStopStage(hWP);                     % does not wait for a display timer
```

Manual movement buttons submit relative XY requests. Nonzero Z button requests
are rejected by this XY integration. Absolute requests return an ID rather than
an assumed position. Line scans wait for that ID's confirmed completion and
settling, then recheck XY at each finite waveform boundary. Faults abort the run.
For tiled finite grabs, use `wpRunStageGrabs(hWP, stagePath)`; it starts one GRAB
after each confirmed XY move. Legacy frame/volume callbacks cannot safely move
between continuously acquired frames and now fail closed instead.

## Controller discovery and bounds

Discovery reads COMP, DATE (multiline), SERIAL, VERSION, STAGE (through END),
RES,s, SS, ENCODER, and SERVO. No configuration setters, home, index, or zero
commands are issued. Standard mode is required for motion; compatibility mode
is reported but is not automatically changed. Unsupported or inconsistent
units/configuration leave state unknown and motion unavailable.

The verified controller is H30XYE, firmware 3.29, serial 67752, H101ALI stage,
100 microsteps/micrometre, RES,s=1, SS=100, encoders enabled on X and Y. The
driver checks `SS == microsteps_per_micrometre * resolution_um`. Coordinates
are converted through the reported resolution. The Arduino 2.5 scaling and X
inversion are removed. Service coordinates retain the controller's axes and
origin; old WP geometry needs alignment to that coordinate system before use.

Normal operation has no artificial software travel box (`--radius-um 0`).
The +/-10 mm box belonged only to the initial benchmark and is not a controller
travel limit. Hardware limit-switch checks remain active. An optional box can
still be enabled explicitly for a bounded test:

```powershell
./stage-service/build/proscan-service.exe --enable-motion --anchor-x 8597 --anchor-y -2412 --radius-um 10000
```

Targets must remain 10 micrometres inside this box to allow small positioning
overshoot. Observed hardware limit switches are separate from software bounds;
the service does not claim to know absolute travel endpoints. An active limit
prevents dispatch. No uncertain request is replayed on serial/TCP reconnection.

## Scheduling, state, and failure behavior

One event-loop thread owns serial I/O and hardware state. Windows overlapped
reads/writes and nonblocking sockets avoid blocking on serial replies or slow
TCP clients. A high-resolution waitable timer paces the loop without changing
the system timer period. There is one normal serial transaction outstanding.
Controlled stop (`I` followed by CR) bypasses polling and can be the second
transaction while a query is pending. Queued, undispatched movement is cancelled.
Abrupt stop (`K`) is deliberately not exposed.

The default polling cycle is PS then $,S, with LMT at about 4 Hz. Cycles start
no faster than every 200 ms (5 Hz); missed cycles do not queue. Command dispatch occurs
after any current reply and before the next polling transaction. A second move
is rejected as busy. Relative targets are resolved from fresh measured XY and
dispatched as absolute G commands, avoiding a second coordinate frame.

Completion requires the move acknowledgment, fresh post-ack position/status,
two idle/at-target samples, and continuous settling within a 2 micrometre
tolerance. Completion is never inferred from acknowledgment alone. Idle away
from target for over a second faults the move. A move timeout is 30 seconds.
Serial reply timeout is 400 ms (discovery allows 1500 ms). Timeout/malformed
replies invalidate the connection and the active move becomes unknown. A best
effort controlled stop is issued for uncertain active motion; software cannot
guarantee a physical stop after cable loss. Reconnect only inspects and polls.

Loss of the controlling TCP client requests stop of an active move. A client
heartbeat absent for 3 seconds also requests stop. Heartbeats measure native
transport liveness and continue during long MATLAB execution. The service opens the serial port and
discovers the controller when a TCP client connects. After the last client
disconnects and any pending controlled stop resolves or faults, the service
releases the port and waits on localhost without polling the controller.
The physical joystick remains connected directly to the controller. The next
client gets fresh controller discovery and XY readback.

State contains a session, sequence, monotonic service timestamp, UTC timestamp,
reported XY and ages, requested target, motion/connection validity, active move
ID, limits, errors, configuration, and timings. Completion and fault events are
separate from telemetry. The existing v1 wire protocol still allows one
unacknowledged state frame per client, with newer state replacing the waiting
snapshot. The native worker continuously consumes and ACKs frames independently
of MATLAB scheduling. Its latest-state slot never accumulates history. Its
event queue is limited to 256 entries; overflow faults/closes the connection
rather than silently losing completion/fault events. Outbound queues and input
frame sizes are also bounded. Disconnection/session changes never replay moves.
Monotonic service/native timestamps preserve sample age even while MATLAB is
blocked; neither receipt nor a heartbeat makes old hardware readings fresh.
Control readiness has no catch-up sleep. The 500 ms client and 300 ms service
freshness limits remain unchanged. Stale errors include connection/sample ages.
Mosaic post-slice position checks consume waiting telemetry and fail immediately
if it is stale. The existing pre-trigger check may refresh telemetry for up to
two seconds. The completed slice's controller session must still match, and the
stage must be idle at the planned XY within 2 um.

Diagnostic JSONL writes run on a separate worker with a bounded 256 KiB queue.
The controller loop never waits for disk writes or for the diagnostic queue
lock. If storage stalls, diagnostic lines may be dropped; a later log-only
`diagnostic` record reports `dropped_total`. This does not drop command events
from the TCP event queue or relax position/heartbeat checks. Slow-disk isolation
is covered by a deliberately blocked-sink regression in `proscan-tests`.
Build a candidate without replacing the running executable with
`./stage-service/build.ps1 -BuildDirectory ./stage-service/build/candidate`.

WP retains MATLAB timers for importing command events, reconnecting and the
4 Hz display. These timers no longer service network I/O. Display updates changed text and existing
outline graphics while idle, with no call to refreshPlot. Full scene rebuilds
record `WPFullPlotRebuildCount` and `WPLastFullPlotRebuild_ms` in figure appdata.

## Wire protocol, version 1

TCP binds only to IPv4 localhost and permits one controlling client. Requests
are ASCII LF-terminated lines, at most 512 bytes. IDs are positive increasing
decimal integers (at most 15 digits). The service sends a JSON state first;
requests must use its current session. Never retry a MOVE after a disconnect.

```text
WP1 session id MOVE ABS x_um y_um settle_ms
WP1 session id MOVE REL dx_um dy_um settle_ms
WP1 session id STOP
WP1 session id PING
WP1 session id SNAPSHOT
WP1 session id ACK state_sequence
```

Responses are LF-terminated JSON objects, `v:1`, with type `state` or `event`.
Event phases: accepted, dispatched, moving, settling, completed, stopping,
stopped, rejected, unknown. State progress is reported with active_id, measured
position, and target. Clients must ACK each consumed state to get newer state;
events do not need ACKs. PING is required during motion, at least every second.
The native transport sends it at 0.5-second intervals. Disconnecting a client loses
its pending result; recovery requires state refresh and a deliberate new request.

## Validation and performance

```powershell
./stage-service/build.ps1                # also runs C++ core tests
./stage-service/build-transport.ps1 -Test # native receiver fault/queue tests
./stage-service/start.ps1 -Simulate -Motion -Port 49306
```

Then in a separate MATLAB session with WayPoint on the path:

```matlab
addpath(genpath(pwd));
testStageClient(49306);
testStageFreshness(49306); % delayed callbacks and genuine stale/disconnected data
testStageWrites(49306);   % simulated motion and nested MATLAB callbacks
testIndependentStageReceiver(49306); % 5 s stalled MATLAB, long move/heartbeat
testMosaicTelemetryRecovery(49306); % delayed finite slices, no recovery wait
testMosaicTelemetryGuards; % immediate stale failure, session/position, cancellation
```

The simulator deliberately fragments serial replies and supports fault injection
in the core tests: missing/malformed replies, disconnect, joystick motion,
stop during query/move, cancellation before dispatch, deduplication, bounds,
read-only mode, and reconnect without replay. MATLAB tests cover the real TCP
client, completion gating, finite grabs using a mock ScanImage handle, a busy
MATLAB interval, graphics reuse, and zero full plot rebuilds from telemetry.

The hardware smoke test is explicit and must have exclusive access to COM5:

```powershell
./stage-service/smoke-test.ps1 -Hardware          # inspection only
./stage-service/smoke-test.ps1 -Hardware -Motion  # +100 um, return, stopped 1 mm request, return
```

This test preserves the original benchmark bounds around (8597,-2412) um.
Logs go to `stage-service/logs`. The earlier hardware-only PowerShell benchmark
is retained under `tools/proscan`; do not run it while the service owns COM5.

The ablation playback position guard compares XY readback with the requested
tile rounded to the reported controller resolution, using the same coordinate
serialization and rounding as the MOVE service. Its per-axis tolerance remains
2 um. Planned stage centers and tile-local beam coordinates are not rewritten.
A position error reports planned, rounded, and reported coordinates plus the
per-axis difference; matching the service target alone does not authorize a
different planned tile. The guard also rejects nonfinite readback.

State metrics include serial reply duration, move acknowledgment duration,
accepted-to-dispatch delay, position sampling interval, and move-to-completion
duration including settling. Event timestamps plus a client's receive clock
measure command round trips. Without an independent physical motion signal,
exact physical-stop-to-notification latency cannot be measured; it is bounded
by sampling and controller reporting. Actual acquisition-load validation must
be performed on the microscope. 38400 baud is a separate manual experiment:
`--baud 38400` selects the PC port rate but never changes controller baud.

Protocol reference: [Prior ProScan II manual, sections 6.1-6.3 and 6.15](https://www.prior.com/wp-content/uploads/2026/08/ProscanII_EN_UK_Manual.pdf).
