# VirtualStage MATLAB client

`VirtualStage` implements the cached XY model and MATLAB command/event side of
[the contract](../VirtualStage-contract.md). WayPoint stores the client in `app.Stage`; its UI and scan coordinator use this
XY client directly. Z remains with ScanImage. MATLAB opens no stage serial port.

```matlab
addpath('WayPoint/movement/virtualstage');
transport = VirtualStageTransport(48231, 'waypoint-local-simulator-token');
stage = transport.Stage;
listener = addlistener(stage, 'PositionChanged', ...
    @(~, e) disp(e.State.Position));
connectionID = stage.connect();
% Once stage.IsReady is true:
moveID = stage.moveTo([100 200]);
result = stage.waitForMove(moveID, 10); % explicit acquisition wait only
% Inspect result.Status and result.CompletionQuality before acquisition.
delete(transport); % releases transport and owned stage; worker enforces lease expiry
```

Start the [external worker](worker/README.md) before connecting. It includes a
simulator that requires no Micro-Manager installation. `VirtualStageTransport`
provides nonblocking loopback TCP, JSON framing, per-response round-trip freshness
bounds, lease renewal and reconnection. Keep the transport handle alive alongside
the stage. The worker sets and verifies **COMP=0 before every ready handshake**.

The injectable `VirtualStage(sendFcn, 'PumpFcn', pumpFcn)` API remains available
for tests and other transports. The send callback must enqueue without waiting
for hardware; the pump must be nonblocking. Incoming decoded messages are passed
to `stage.receive`; unrecoverable loss calls `stage.transportLost`.

The default 100 ms MATLAB service timer pumps transport messages and checks
freshness. Long MATLAB operations must service callbacks. Explicit `disconnect`
is the normal asynchronous shutdown path; wait for its result before deleting the
transport. See [WayPoint integration](integration.md) for controls, scan sequencing and configuration.

## Worker message schema

Every post-handshake message includes `SessionID`. A new session is accepted only
through a `Handshake` tied to an outstanding `connect` command. The worker must
validate controller identity/configuration and COMP readback before setting `Validated=true`. The worker
must not advertise a usable reference or `SettingsValid` until verified.

- `Handshake`: `CommandID`, `ProtocolVersion=1`, `Validated`, `SessionID`, plus
  snapshot fields below. Completes the connect request. To recover, the transport
  explicitly calls `connect()` and performs another validated handshake; the
  client never replays an old move.
- `Snapshot`: `SequenceNumber`, `State`, `SampleAge_s`, `TransportDelayBound_s`.
  `State` contains every worker-owned field in `VirtualStage.initialState()`;
  local origin, result history, heartbeat, session and sequence fields are ignored.
  Use infinity for unknown sample age or delay bound, which inhibits movement.
  The delay bound must be independently maintained by the transport, not guessed
  by subtracting timestamps on different machines.
- `Heartbeat`: strictly increasing `Counter`. A new counter refreshes worker
  liveness, not sample age. A delayed snapshot cannot refresh the heartbeat.
- `Accepted`: `CommandID`, plus a snapshot representing accepted state (required
  for moves). Acceptance must precede a successful move result. Accepted relative
  moves carry their worker-resolved absolute `TargetPosition` in the snapshot.
- `Result`: `CommandID`, `Result`, optionally a snapshot. `Result` contains the
  contract's terminal fields including `Status`, `Code`, `CompletionQuality` and
  motion certainty. The client adds command identity/type. Completion decisions
  belong to the worker; the client does not infer arrival from a position update.

Outgoing command envelopes carry protocol/client/command/session identity,
`CommandType`, `Payload`, and `SettingsRevision`. Move payloads contain `Position`
for `moveTo` and `Delta` for `moveBy`/`jog`. Configure sends its settings struct as
payload. `ackResult` acknowledges a received terminal result. Client lease traffic
is the transport's responsibility, independent of changes in position.

`Settings` and feedback properties are read-only. `configure` sends a proposal and
only a worker snapshot changes effective settings. `Settings.JogStep_um`, if used,
is an application UI preference rather than a worker setting in this client.
Unknown hardware capabilities are never synthesized. `SettingsValid=false` blocks
motion until the worker has confirmed the settings and limits. Local readiness is
an advisory guard; the worker must revalidate every command.

## Events and results

Event data holds value snapshots (`State`, `PreviousState`), `SessionID`,
`SequenceNumber`, `LocalRevision`, `CommandID` and `Result`. Acceptance/result
snapshots are applied atomically with their lifecycle events. Listener commands
are queued until the batch ends. Incoming state must contain only MATLAB value
types, not mutable handles. MATLAB's native event notification handles individual
listener execution; the dispatcher catches notification errors and continues with
subsequent event types.

`getResult(id)` retrieves a terminal result or empty while unresolved. `retry(id)`
resubmits the identical envelope only for unresolved same-session commands; worker
deduplication is mandatory. A wait timeout does not stop a move. Terminal results
are immutable and delivered once even when retransmitted. This version retains
client results for the object's lifetime; create a new object between independent
sessions if ledger memory needs to be reclaimed.

A changed coordinate reference inhibits movement until `setOrigin` or
`resetOrigin` acknowledges fresh feedback. Setting origin does not move hardware.
Loss retains the last numeric position with `PositionValid=false`, terminalizes
unresolved commands as `UnknownOutcome`, and leaves physical motion unknown.

Run deterministic client tests without hardware:

```matlab
addpath('WayPoint/tests');
testVirtualStage
```
