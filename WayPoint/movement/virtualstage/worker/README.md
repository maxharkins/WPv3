# External Micro-Manager stage worker

The worker owns the XY controller in a dedicated Python hardware process. A
separate server process handles loopback TCP, heartbeat and synchronization, so
an adapter call holding Python's GIL cannot freeze transport liveness. MATLAB
uses `VirtualStageTransport`; Micro-Manager is never loaded into MATLAB.

## Run the simulator

Python 3.10 or later is sufficient; the simulator needs no third-party packages.
From the repository root:

```sh
python3 WayPoint/movement/virtualstage/worker/stage_worker.py \
  --config WayPoint/movement/virtualstage/worker/simulator.json --port 48231
```

In MATLAB:

```matlab
addpath('WayPoint/movement/virtualstage');
transport = VirtualStageTransport(48231, 'waypoint-local-simulator-token');
stage = transport.Stage;
stage.connect();
% Wait for stage.IsReady through UI events or service callbacks.
% Then, in an acquisition coordinator:
id = stage.moveTo([100 200]);
result = stage.waitForMove(id, 10);
assert(strcmp(result.Status, 'Succeeded'));
assert(strcmp(result.CompletionQuality, 'Verified'));
% Normal shutdown: submit disconnect and observe its result before deleting.
disconnectID = stage.disconnect();
% Keep dispatching until ~isempty(stage.getResult(disconnectID)).
% delete(transport) releases the socket and MATLAB service timer.
```

Hold the transport handle for the lifetime of the stage. Deleting the transport
also deletes its owned stage. Long MATLAB operations must service callbacks;
otherwise the worker's controlling-client lease expires and requests a stop.
`StartTimer=false` permits deterministic/manual pumping with `stage.service()`.
The CLI reports the bound port as one JSON line; `--port 0` selects a free port.
It does not launch or compile anything inside MATLAB. Start the worker explicitly
or through the workstation's normal process supervisor.

Snapshots include `OwnerClientID`. Ready/Idle hardware telemetry does not by
itself grant motion ownership: the MATLAB transport requires a validated
handshake. While XY is stationary, ownership lasts for the live TCP connection;
delayed MATLAB callbacks do not surrender it. Closing the socket releases idle
ownership. The lease watchdog still stops active XY motion when servicing is
lost. Old buffered replies inhibit the next move/exposure until a fresh Sync
arrives; old data alone does not establish that the TCP connection failed.
`NotOwner` and `ClientLeaseExpired` trigger reconnection, never motion replay.
Historical rejection results replayed by the worker are acknowledged without
restarting recovery. Treating a replay as a fresh failure would drop its ACK
and cause an infinite handshake/rejection loop.
Each successful handshake advances a MATLAB control generation; an active
scan is invalidated if that generation changes, even within the same worker
session. New planned XY moves check the expected generation before submission.
Waveform generation services the transport between sampling/calibration steps.
Restart WayPoint to load transport/class updates, and restart the XY worker
to load worker updates. Keep the production worker's existing hardware JSON.

## Configure real hardware

Install the pinned binding into a Python environment matching the installed
Micro-Manager adapter API and architecture:

```sh
python3 -m pip install -r WayPoint/movement/virtualstage/worker/requirements.txt
```

Copy `hardware.example.json` to `hardware.local.json` (ignored by Git) and fill in:

- `adapter_paths`: installed Micro-Manager device adapter directories.
- `devices`: the XY controller and required hub/serial dependencies, in load order.
  `pre_init_properties` contains device/property/value entries applied before
  initialization. Do not include ScanImage-owned cameras, Z or acquisition devices.
- `xy_label`: the configured XY device label. The worker checks its loaded adapter
  library and device name. Add `identity_properties` for serial/model readback
  checks, each with `device`, `property`, and expected `value`.
- `comp_property`: device/property mapping for **COMP**, defaulting to `xy_label`
  and `COMP`. At initialization and every connect, the worker writes **`0`** and
  requires numeric zero readback **before the handshake**. Failure returns
  `COMPVerificationFailed` and the MATLAB client enters `Faulted`. No ready
  connection is granted. Correct the adapter condition and explicitly connect
  again; restart the worker when changing its configuration file. If the adapter does not expose this setting as a readable/writable
  Micro-Manager property, adapter support must be added; the worker does not guess
  a raw serial command.
- `initialization_audited_no_motion`: set true only after verifying that loading,
  initialization and configured pre-init properties do not home, zero or move the
  actual stage. The example deliberately cannot initialize hardware as supplied.
- `position_source`: `Encoder`, `ControllerReported`, `Estimated`, or `Unknown`.
  Set `feedback_verified` only after validating that readback and busy semantics
  establish physical arrival for this controller. Unverified controller-reported
  feedback permits monitoring but inhibits motion. Estimated motion is enabled
  only for `Estimated` with `AllowEstimatedCompletion=true` and returns
  `EstimatedCompletion`, never `Verified`.
- `stop_supported`: true only after validating the adapter's stop behavior.
  Unsupported stop is explicitly rejected during motion. A blocked native call
  cannot be interrupted by the worker's serialized stop command.
- `settings.SoftLimits_um`: `[xmin xmax; ymin ymax]` in controller µm. Set
  `travel_limits_verified` after measuring/confirming these bounds. Runtime
  `configure` may narrow, but cannot extend beyond these startup bounds.
- Optional `limit_properties`: entries with `name`, `device` (default XY),
  `property`, `asserted_values`. Unknown/unsupported switches remain invalid rather
  than being presented as confirmed clear. Asserted switches inhibit new moves;
  crossing a software limit or hitting a mapped switch during motion requests stop
  and fails that move. Recovery away from an asserted switch is not implemented.
- Replace the shared `token` with a locally generated secret of at least 16
  characters and give the same token to `VirtualStageTransport`. The server binds
  only `127.0.0.1`; it accepts one controlling TCP connection at a time.

Run the same command as the simulator with `--config hardware.local.json`.
No homing, controller zeroing, automatic test move, or motion replay occurs during
connect/recovery. COMP setup is a mandatory configuration write, not a move.
The worker creates a new coordinate-reference ID on hardware reinitialization, so
MATLAB must acknowledge a changed reference with `setOrigin` or `resetOrigin`.

Micro-Manager API sources:
[Python bindings](https://github.com/micro-manager/pymmcore) and
[Core API](https://micro-manager.org/apidoc/MMCore/latest/class_c_m_m_core.html).
Core's position API alone does not establish encoder feedback or adapter stop,
limit and joystick capabilities. These must be validated on the actual hardware.
The worker polls; it cannot identify joystick interference separately from
controller motion. Exclude joystick use during acquisition through the workstation
operating procedure. This capability is explicitly reported as unobservable.

## Protocol and reliability

Packets are UTF-8 JSON objects terminated by newline, limited to 2 MiB on input.
Each MATLAB request is `{Token, Message}`. Command messages use the VirtualStage
contract. `Sync` messages contain `Type`, `ClientID` and a unique `Nonce`; the server
replies with `{Type:"Sync", Nonce, Messages:[...]}`. Each reply drains queued
acceptance/results/heartbeats and appends the newest complete snapshot. Unknown
numeric values use JSON null; MATLAB restores unknown XY to NaN and unknown age to
infinity.

The transport measures each sync request's own monotonic round trip. The server
stamps sample age at response serialization. The round trip bounds response
transit without comparing clocks in MATLAB and Python. Responses taking more than
one second are discarded, the connection is invalidated and no movement is
replayed. Socket reads, writes and connect use nonblocking Java NIO in MATLAB.
Sync renews the client lease independently of position changes. Cached hardware
sample age expires independently of server heartbeat. Configure the worker's
heartbeat interval/timeout and lease in seconds; MATLAB's default service timer
is 100 ms and sync is requested at most every 50 ms.

Hardware commands are serialized. Ordinary moves reject busy hardware; opt-in
acquisition moves may use the bounded queue described below. The worker resolves
relative moves from fresh hardware readback, validates current and target
positions, captures settings revision and publishes acceptance before commanding
motion. Verified completion requires not busy and fresh samples inside tolerance
for the settling interval. Stop completion additionally requires stationary
samples. Timeouts request a bounded stop; inability to verify stopping produces an
unknown outcome, never a claimed cancellation.

The command ledger holds up to 10,000 command IDs per hardware session, with
identical retries returning recorded acceptance/results. IDs are not evicted and
cannot execute a second time. A full ledger refuses further commands; restart the
worker between independent runs. On reconnect, MATLAB includes its known IDs and
the worker replays their retained, unacknowledged outcomes. MATLAB terminal results
remain immutable if it already reported an unknown outcome after a lost link.
New clients cannot take ownership until the prior client's lease expires or it
disconnects. TCP backpressure/overflow closes the client and leaves lease handling
to the hardware process. Unacknowledged terminal results remain in the ledger.

Ordinary controller errors trigger bounded-interval reinitialization and a new
session, never replaying requests from the old session. A hardware process crash
creates fresh IPC queues before restart. If a native adapter call hangs forever,
the server stays responsive but hardware samples expire; stops cannot be guaranteed
and hardware readiness cannot recover until the call returns or the worker is
restarted. Core timeouts are configured, but cannot make an uncooperative native
adapter interruptible. SIGTERM/normal server shutdown requests a stop; killing a
process is not evidence of physical stopping.

## Tests

```sh
python3 -m unittest discover -s WayPoint/movement/virtualstage/worker -v
```

With the simulator server running on port 48231:

```matlab
addpath('WayPoint/tests');
testVirtualStage;
testVirtualStageTransport(48231);
```

The tests exercise the state machine, actual socket framing, MATLAB Java NIO and
JSON conversion, moves, limits, stop, lease loss, reconnects and mandatory COMP
verification. On POSIX, they also pause the simulated hardware child to confirm
that server heartbeats continue while hardware samples age. They do not validate real controller motion or a vendor adapter.

## MATLAB failure diagnostics

Scan failures append `XY diagnostics:` to the error and retain the structured
snapshot in `getappdata(app.UIFigure,'WPLastScanRun').XYDiagnostics`.
`app.Stage.diagnostics()` also returns a snapshot without querying hardware.
It includes XY position/target/offset, motion state, feedback and heartbeat ages,
configured deadlines (including the worker client lease), and TCP synchronization
request/response times, last round trip, pending request age and response summary.
Transport times are seconds since transport creation, not wall-clock timestamps.
`Transport.LastFailure` preserves transport evidence before socket reset; it may
refer to an earlier failure after recovery. Inf/NaN denote unavailable samples.
The response summary excludes authentication tokens. Client lease duration is
reported from settings; the worker's actual lease age is not measured by MATLAB.
Restart WayPoint to load these class changes. No timeout or motion policy changes
are made by diagnostic collection.

XY errors identify the failed check and function. Deadline errors report measured
elapsed time and the applied timeout; readiness errors list each failing gate.
Position and state checks explicitly have no timeout. Worker-side move/lease
expiry evidence is retained at the triggering sample, before stop verification.
Restart both WayPoint and the XY worker for these messages.

## Open-loop acquisition dispatch

The MATLAB setting `Scanning.OpenLoopMotion` bypasses UI position-age and arrival
gates only within scans/mosaics. `moveToAssumed` submits absolute XY targets with
`QueueDuringAcquisition=true`. The worker still validates ownership, reference,
limits and physical completion. Up to 128 busy acquisition moves may wait in a
FIFO; duplicate IDs do not enqueue twice. A queued command is accepted when it
starts, and is not replayed on reconnect. Stops, lease loss, connection loss and
hardware faults discard pending acquisition moves. Manual moves retain the
original readiness checks and reject busy hardware.

`wpExecuteMosaicPlan(app,plan)` uses ScanImage grabs at each tile/Z target and the
same acquisition motion policy. An optional capture IO can be supplied for tests
or a custom acquisition coordinator. This branch has no mosaic designer/start
button; the execution entry point is callable from MATLAB. Settings changes to
OpenLoopMotion are applied at scan start without re-slicing prepared waveforms.
