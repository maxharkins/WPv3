# VirtualStage state and command contract

Status: contract, version 1. The standalone [MATLAB client](virtualstage/README.md)
implements the cached model and client protocol. The [external Micro-Manager
worker and TCP transport](virtualstage/worker/README.md) implement hardware ownership
and the connection. The WayPoint interface and plan coordinator use `app.Stage`
for XY and ScanImage for Z; see [integration](virtualstage/integration.md).

## Ownership and scope

`VirtualStage` is a MATLAB `handle` object holding one authoritative cached
projection of physical XY state. Property reads and derived properties never
perform I/O. Public methods submit asynchronous requests; a MATLAB dispatcher
applies worker updates and emits events on the MATLAB execution thread.

An external, prebuilt worker owns the Micro-Manager Core instance, device
configuration, controller connection, polling, move execution, limit enforcement,
timeouts, and completion decisions. MATLAB never accesses that Core or controller
directly. The worker serializes Core calls; an independent worker heartbeat must
continue even when a hardware call stalls. A heartbeat does not prove hardware
health. Hardware calls must have bounded timeouts; a blocked adapter may prevent
prompt stop execution and must be reported as such.

During initialization and every connect, the worker must set stage **COMP to 0**
and verify zero readback before sending a ready handshake. Failure must report
`COMPVerificationFailed`; the connection cannot become ready.

The worker loads only the configured XY controller and required dependencies.
ScanImage retains ownership of Z and acquisition hardware. Graphics, FOV dimensions,
calibration transforms, waypoints, paths, and acquisition sequencing remain outside
`VirtualStage`. There is one controlling MATLAB client per worker; monitoring
clients, if added later, cannot submit motion.

## Coordinate and feedback rules

- Positions are finite `[x y]` vectors in micrometers in the configured controller
  frame. Unknown positions initialize to `[NaN NaN]`; startup never assumes zero.
- `UserPosition = Position - ZeroOffset`. `moveTo` accepts controller coordinates;
  UI code converts user coordinates by adding the captured `ZeroOffset`.
  `moveBy` and `jog` accept displacements in the same axis directions.
- `setOrigin` changes only the MATLAB user offset. It never invokes controller
  zeroing or homing. Origin changes do not alter an accepted target.
- Position readback is classified as `Encoder`, `ControllerReported`, `Estimated`,
  or `Unknown`. A controller-reported value is not assumed to be encoder feedback.
  HardwareInfo records its documented meaning and observed capabilities.
- `PositionValid` means the cached sample has a known coordinate reference,
  acceptable quality for the selected operation, and acceptable age. It does not
  mean encoder-confirmed accuracy. Acquisition requiring physical verification
  must explicitly require `Encoder` or a validated controller feedback capability.
- Adapter-cached commanded positions cannot establish physically verified
  completion. An explicitly enabled estimated mode reports `EstimatedCompletion`;
  it never silently satisfies a verified-completion requirement.

## Cached state

All worker-owned fields arrive together in complete snapshots. MATLAB-owned
origin and local transport health are combined into the public cached state.

| Field | Meaning / initial value |
| --- | --- |
| `Position` | Last reported XY; `[NaN NaN]` initially; retained on loss |
| `TargetPosition` | Last worker-accepted target; `[NaN NaN]` until acceptance |
| `ZeroOffset` | MATLAB-owned user offset; `[0 0]` initially |
| `ConnectionState` | `Disconnected`, `Connecting`, `Ready`, `Reconnecting`, `Faulted` |
| `MotionState` | `Unknown`, `Idle`, `Moving`, `Settling`, `Stopping` |
| `MotionSource` | `None`, `Command`, `External`, `Unknown` |
| `PositionValid`, `PositionSource` | Validity and feedback classification above |
| `CoordinateReferenceID` | Identity of the current controller coordinate frame |
| `LastSampleTime` | Worker monotonic time of last successful position query |
| `LastHardwareContact` | Worker monotonic time of last successful controller communication |
| `LastHeartbeat` | MATLAB monotonic receipt time of latest worker heartbeat |
| `ActiveMoveID` | Accepted, nonterminal move ID, or empty |
| `LastMoveResult` | Most recent terminal move result, or empty |
| `SessionID` | New UUID at worker start and every hardware reinitialization |
| `SequenceNumber` | Strictly increasing snapshot number within a session |
| `LimitState` | Per-axis limit readings and validity; unsupported is unknown |
| `LastError` | Code, message, severity, command ID, time, and latched status |
| `ActiveFaults` | Current faults and motion-inhibition reasons, initially empty |
| `HardwareInfo` | Identity, adapter/Core versions, configuration fingerprint, capabilities |
| `Settings`, `SettingsRevision` | Worker-acknowledged effective settings and revision |

`Ready` connection means the validated controller link is usable; it does not
imply idle, no fault, fresh position, or permission to move. Unsupported limit
switches must never appear as confirmed clear.

Worker timestamps are relative to that session's monotonic clock. MATLAB clocks
are a separate domain: never subtract their raw values. Snapshots carry worker
sample age at publication; MATLAB adds elapsed local time since receipt and a
conservative transport-delay bound from the liveness exchange. If that bound is
unavailable or exceeded, freshness is unknown and motion is inhibited. UTC times
may be included for logs but never govern deadlines.

Derived properties use only cached values:

| Property | Definition |
| --- | --- |
| `IsConnected` | Connection is `Ready` and worker lease is live |
| `IsMoving` | Motion is `Moving`, `Settling`, or `Stopping` |
| `IsStale` | Position age is unknown or exceeds `PositionStaleTimeout_s` |
| `IsReady` | Connected, valid reference and fresh position, `Idle`, no blocking fault, valid effective settings |
| `IsSettled` | Fresh, valid feedback and worker-confirmed `Idle` after settling |
| `PositionAge_ms` | Conservative age estimate; infinity when unknown |
| `DistanceToTarget` | Euclidean distance in µm, or NaN without valid position/target |
| `UserPosition` | `Position - ZeroOffset` |

`IsMoving=false` with `MotionState=Unknown` is not evidence that motion stopped.
`IsSettled` alone does not establish that a particular move succeeded.

## Connection transitions

| From | Trigger | To and required action |
| --- | --- | --- |
| `Disconnected` | `connect` | `Connecting`; attach to or launch worker asynchronously |
| `Connecting` | Validated identity, settings, reference and initial readings received | `Ready`; publish complete initial snapshot |
| `Connecting` | Retryable failure | `Reconnecting`; publish reason and retry with bounded backoff |
| `Connecting` / `Reconnecting` | Identity/configuration mismatch or nonretryable failure | `Faulted`; require correction and explicit `connect` retry |
| `Ready` | Hardware failure, stale feedback, transport loss, or heartbeat timeout | `Reconnecting`; invalidate position, set motion `Unknown`, resolve outstanding commands as described below |
| `Reconnecting` | Successful validation and fresh synchronization | `Ready`; never replay motion |
| Any connected state | Explicit `disconnect` | Stop if needed, await outcome up to deadline, then `Disconnected`; unresolved motion becomes unknown |
| `Faulted` | Explicit `connect` after correction | `Connecting` |

Automatic recovery never homes, changes the hardware origin, or moves the stage.
A changed coordinate reference invalidates the user origin and requires explicit
reference acknowledgement through `setOrigin` or `resetOrigin` before motion; retaining the old numeric offset is not
permission to reuse it. A worker restart terminates the old session. Delayed
messages from it cannot restore state or complete a new command.

## Motion transitions

These transitions require a usable link; connection loss overrides motion to
`Unknown`. Observed motion includes joystick activity outside MATLAB.

| From | Trigger | To and action |
| --- | --- | --- |
| `Unknown` | Fresh feedback proves stationary for configured settling interval | `Idle` |
| `Unknown` / `Idle` | Hardware motion observed without active command | `Moving`, source `External` |
| `Idle` | Move accepted | `Moving`, source `Command`; set active ID and target before issuing device call |
| `Moving` | Command target within tolerance and trustworthy busy indication is clear, if supported | `Settling`; start continuous settling interval |
| `Moving` external | Fresh feedback indicates motion ceased | `Settling`; no command result implied |
| `Settling` | Motion resumes, busy reasserts, or command leaves tolerance | `Moving`; reset settling interval |
| `Settling` | Continuous interval passes with fresh qualifying samples | `Idle`; active move succeeds if its completion requirements are met |
| `Moving` / `Settling` | Accepted stop, deadline, limit violation, or detected interference | `Stopping`; request hardware stop when supported |
| `Stopping` | Fresh stationary feedback passes settling interval | `Idle`; terminalize interrupted move and stop request |
| Any | Feedback lost or unresolvable device error | `Unknown`; invalidate position and resolve command outcome conservatively |

Busy alone is insufficient to prove completion. For a commanded move, every
qualifying settling sample must be fresh and satisfy per-axis
`abs(Position - TargetPosition) <= PositionTolerance_um`. The worker must obtain
at least two qualifying samples spanning `SettleTime_ms`, including a sample at
or after the end of the interval. Poll interval, maximum sample gap, stationary
epsilon, and busy semantics must be validated per adapter. Idle/external stopping
uses stationarity over that interval rather than distance to a commanded target.
A zero-distance move still obtains fresh qualifying feedback before completion.

Joystick activity during a command is not silently accepted as success. Detectable
external interference stops and fails the command with `ExternalInterference`.
If the controller cannot distinguish joystick input, HardwareInfo states that
limitation; acquisition requires an operational joystick exclusion policy.

## Command lifecycle and transport

The protocol is transport-independent. Every command envelope contains:
`ProtocolVersion`, `ClientID`, globally unique `CommandID`, expected `SessionID`,
`CommandType`, payload, and expected `SettingsRevision`. The connect handshake
establishes the session before motion can be submitted.

1. MATLAB allocates an ID and records `Pending`; submission returns immediately.
   This is not worker acceptance and does not update `TargetPosition`.
2. Worker validates schema, session, authority, effective settings, feedback,
   state, capability, and limits. It sends either `Accepted` or terminal `Rejected`.
3. Acceptance atomically records the active ID, resolved absolute target,
   effective settings revision and deadline before issuing the Core call. The
   acceptance snapshot exposes these fields. A device-call failure after this
   point is a failed accepted command, not a rejection.
4. Worker publishes progress snapshots, then one immutable terminal result.
   Results are retained in a bounded per-session ledger and acknowledged by MATLAB;
   an attached client can request unacknowledged results during synchronization.
5. Same-session retries with the same ID and identical payload return the recorded
   acknowledgement/result without executing again. Reusing an ID with another
   payload is rejected. Deduplication has a documented retention horizon; after
   that horizon, reject an expired ID rather than execute it again.

There is one active move and no implicit motion queue. A second move is rejected
with `Busy`; it neither supersedes nor cancels the first. Stop has priority over
new motion, but cannot interrupt an uninterruptible Core call. The worker keeps
polling after command acceptance and while idle. Position events may be coalesced;
acceptance and terminal outcomes must remain retrievable.

If an acknowledgement is lost, query/retry the same ID in the same session.
Never allocate a new ID merely to retry an uncertain move. A session change or
unrecoverable transport failure terminalizes unresolved accepted or pending
requests locally as `UnknownOutcome` unless a retained authoritative result can
be retrieved. MATLAB delivers one terminal event per ID; later evidence can be
logged but cannot silently rewrite the delivered result. Physical motion may
continue after an unknown outcome. Recovery must synchronize actual state first.

The worker enforces a controlling-client lease. On lease expiry it rejects new
motion, attempts to stop an active move, and records the resulting outcome. Stop
failure or unsupported stop produces unknown motion, not a claim of cancellation.

## Public methods

| Method | Contract |
| --- | --- |
| `connect()` | Returns request ID; repeated calls while connecting are idempotent; completion is observable through connection state |
| `disconnect()` | Returns request ID; inhibits new moves, attempts bounded stop if needed, then releases client connection |
| `moveTo(xy)` | Returns move ID; absolute controller-frame target |
| `moveBy(delta)` | Returns move ID; worker resolves against fresh readback at acceptance, never the MATLAB cache |
| `jog(delta)` | Finite relative move with the same semantics as `moveBy`; not continuous velocity motion |
| `stop()` | Returns stop request ID; available without valid position whenever worker transport is live |
| `setOrigin()` | Local operation; requires fresh valid position; capture Position as ZeroOffset and record reference ID |
| `resetOrigin()` | Local operation; set ZeroOffset to `[0 0]` in the acknowledged current frame |
| `waitForMove(id, timeout_s)` | Explicit blocking wrapper that services dispatcher updates; returns terminal result; local wait expiry does not cancel hardware motion |
| `assertReady()` | Cached check; throws with concrete inhibition reason; worker still independently revalidates every command |
| `refresh()` | Returns request ID; asynchronously requests fresh hardware readings and a complete snapshot |
| `configure(settings)` | Returns request ID; validates and applies settings atomically while idle; publishes effective revision or rejects |

Origin acknowledgement requires a validated current reference and fresh feedback,
but not `IsReady`; otherwise reference invalidation would prevent its own recovery.
The worker separately requires soft limits to be valid for the current reference.

Invalid argument shapes, nonfinite values, and local programming errors throw
synchronously before submission. Remote rejections and failures arrive through
results. Do not call `waitForMove` from event listeners; listeners must return
promptly. Local wait timeout returns `WaitTimedOut` separately from the immutable
move result and leaves the ID available for a later wait/query.

Stop acceptance means the stop request was admitted, not that hardware is stopped.
Stopping an active move marks it `Cancelled` only after stationary feedback is
verified. The stop request has its own success/failure result. Stopping external
motion does not fabricate a move result. If already stationary, obtain fresh
feedback and acknowledge a successful no-op stop. Unsupported stop is rejected
with `Unsupported`; motion remains accurately represented.

## Settings and enforcement

`Settings` is read-only as a whole from client code; changes use `configure`.
Initial connection can expose readable state with motion inhibited until mandatory
limits and feedback policy are explicitly configured. Effective settings include:

- `JogStep_um` (UI default only), `SettleTime_ms`, `PositionTolerance_um`.
- `MoveTimeout_s`, `StopTimeout_s`, `PositionStaleTimeout_s`.
- `PollIntervalIdle_s`, `PollIntervalMoving_s`, `MaxSampleGap_s`.
- `HeartbeatInterval_s`, `HeartbeatTimeout_s`, `ClientLeaseTimeout_s`.
- `SoftLimits_um` as `[xmin xmax; ymin ymax]`, tied to the coordinate reference.
- `SpeedPercent` and `AccelerationPercent` only when the adapter provides a
  validated mapping; unsupported settings are rejected, never silently ignored.
- Required feedback quality and explicit permission for estimated completion.

The worker enforces settings independently of MATLAB. Requested values must be
within validated hardware constraints. Soft limits apply to the resolved absolute
target and permitted travel path; unknown absolute travel endpoints are not
invented. Hardware safety limits remain separate from software limits. A limit
switch assertion during a command triggers a stop and `LimitHit`; supported,
deliberate recovery away from a switch requires a separately specified policy.
Version 1 rejects normal moves while a limit switch is asserted.

`JogStep_um` is MATLAB-owned UI configuration; all settings affecting execution
are worker-acknowledged. Updating the jog default does not change worker revision.

The move deadline starts at acceptance and includes device execution and settling.
On expiry, request stop and resolve as `TimedOut` with final motion certainty after
at most `StopTimeout_s`. A timeout does not imply that the stage stopped. An
accepted command captures its settings; configure is rejected while it is active.

## Results and MATLAB events

A terminal result contains `CommandID`, `SessionID`, command type, status, code,
message, accepted target if any, final position and its validity/source, completion
quality, final motion certainty, settings revision, and worker start/end times.
Statuses are `Succeeded`, `Rejected`, `Cancelled`, `Failed`, `TimedOut`, and
`UnknownOutcome`. `EstimatedCompletion` is a completion quality, not verified
success. MATLAB keeps results by ID; `LastMoveResult` alone is not a result ledger.

Each event carries an immutable `State` snapshot, `PreviousState`, session,
sequence number, local revision, command ID if applicable, and result if terminal.
The dispatcher applies the entire update before notifying listeners. Listener
commands are queued until dispatch finishes, so they cannot change state midway
through the current event batch. Local origin and liveness changes increment a
local revision without inventing worker sequence numbers.

| Event | Trigger |
| --- | --- |
| `StateChanged` | Any applied public-state change, including validity/freshness |
| `ConnectionChanged` | Connection state changes |
| `FaultChanged` | Active fault set, severity, or cleared state changes |
| `LimitChanged` | Limit values or validity change |
| `OriginChanged` | Offset or acknowledged coordinate reference changes |
| `TargetChanged` | Accepted target changes |
| `MotionChanged` | Motion state or source changes |
| `PositionChanged` | XY changes beyond notification epsilon; first known position also emits |
| `CommandAccepted` | Worker accepts a request; includes resolved target for moves |
| `CommandRejected` | Request is terminally rejected |
| `CommandFinished` | Every command terminal outcome, including stop/configure requests |
| `MoveCompleted` | Move succeeds; completion quality must be inspected |
| `MoveFailed` | Move is rejected, cancelled, failed, timed out, or has unknown outcome |

For one update, event order is: `StateChanged`, `ConnectionChanged`, `FaultChanged`,
`LimitChanged`, `OriginChanged`, `TargetChanged`, `MotionChanged`, `PositionChanged`,
`CommandAccepted`, `CommandRejected`, `CommandFinished`, then the applicable move
terminal event. Emit only applicable events. For fast moves the protocol preserves
acceptance before terminal delivery even if progress snapshots are coalesced.
Every listener sees the same fully applied state for that batch. Callback errors
are logged and isolated; they do not prevent other listeners receiving events.

Stationary sampling updates sample age without position callbacks. Heartbeats
have their own counter and worker timestamp and do not fabricate position samples.
Freshness expiry or lease expiry must emit a state change even without worker
messages. MATLAB timers run only when MATLAB can dispatch; after a long MATLAB
stall, recompute freshness before allowing any cached readiness decision.

Within an established session, discard snapshots with sequence numbers no greater
than the latest applied snapshot. Establish a new session only through a validated
handshake, not an unsolicited snapshot. Terminal ledger messages are processed by
command identity even if their accompanying snapshot is obsolete; obsolete state
must not overwrite newer state. Emit a terminal event only once per command ID.

## Fault and recovery policy

Transient faults clear after a successful validated refresh; latched faults remain
motion-blocking until their cause is corrected and an explicit reconnect validates
the device. Retaining `LastError` for diagnostics does not itself mean a fault is
active. The snapshot must expose active faults separately from error history.

On restart/reinitialization: create a new session, invalidate outstanding commands,
revalidate identity and coordinate reference, read fresh state, and publish one
complete snapshot. Reattaching to an existing worker first synchronizes its active
command and result ledger. No automatic movement, homing, hardware zeroing,
configuration-driven movement, or command replay is allowed during startup or
recovery. Configuration loading must be audited for adapter initialization motion.

## Micro-Manager boundary

Use Core position, move, busy and stop operations through the worker. Core exposes
XY positions in micrometers; individual adapter behavior still determines whether
the readback reflects measured or commanded position. See the official
[Core API reference](https://micro-manager.org/apidoc/MMCore/latest/class_c_m_m_core.html)
and [Java Core reference](https://micro-manager.org/apidoc/mmcorej/latest/mmcorej/CMMCore.html).
The [XYStage adapter interface](https://micro-manager.org/apidoc/MMDevice/latest/class_m_m_1_1_x_y_stage.html)
defines position and busy operations; it does not establish encoder quality,
joystick observability, limit-switch reporting, or reliable stop behavior for a
particular controller.

The worker must poll unless the selected adapter has validated equivalent update
coverage. Callbacks can reduce latency but cannot replace independent hardware
health checks. Avoid a long blocking wait-for-device loop as the worker's only
execution mechanism; keep transport/liveness responsive and perform deadline and
stop processing between bounded device calls. Pin and report the tested Core and
adapter versions. Worker language, IPC transport, polling rates, and controller
adapter remain implementation choices subject to the behavior above.

## Review scenarios before implementation

1. Startup shows unknown XY and disabled movement, then becomes ready from one
   validated snapshot without moving hardware.
2. Stationary polling refreshes sample age without position callbacks; unplugging
   the controller is detected even while the worker heartbeat continues.
3. Joystick motion updates graphics, resets settling, and never fabricates command
   completion. Observable interference interrupts an active command.
4. A normal move emits acceptance, progress, qualifying settling and exactly one
   terminal result; acquisition waits for that ID and required completion quality.
5. A duplicate submission executes once; an out-of-order snapshot cannot revert
   state; a lost acknowledgement can be recovered from the same-session ledger.
6. Target reached with busy asserted, stale readback, or an insufficient settling
   window cannot complete a verified move.
7. Stop during movement, unsupported stop, stop failure and move timeout accurately
   distinguish command outcome from whether hardware is known to be stationary.
8. Worker crash after sending motion produces unknown outcome and no replay;
   restart synchronizes position and detects a changed coordinate reference.
9. Origin changes never move hardware or modify an accepted target; relative moves
   resolve against fresh worker feedback rather than a stale UI position.
10. Adapter-estimated feedback is visibly classified and cannot satisfy a request
    for verified completion. Unknown limits never appear confirmed safe.
