# VirtualStage MATLAB client

`VirtualStage` implements the cached XY model and MATLAB command/event side of
[the contract](../VirtualStage-contract.md). It does not replace the legacy
writable XYZ `hStage` or open controller serial ports. Z remains with ScanImage.

```matlab
addpath('WayPoint/movement/virtualstage');
stage = VirtualStage(@enqueueWorkerMessage, 'PumpFcn', @pollWorkerMessages);
listener = addlistener(stage, 'PositionChanged', ...
    @(~, e) disp(e.State.Position));
connectionID = stage.connect();
% Once stage.IsReady is true:
moveID = stage.moveTo([100 200]);
result = stage.waitForMove(moveID, 10); % explicit acquisition wait only
% Inspect result.Status and result.CompletionQuality before acquisition.
delete(stage); % worker must enforce client lease expiry independently
```

`enqueueWorkerMessage` and `pollWorkerMessages` are application-provided transport
functions, not included hardware functions. The send callback must enqueue quickly
without waiting for hardware. The pump must be nonblocking. A transport calls
`stage.receive(decodedStruct)` for incoming messages and
`stage.transportLost(reason)` on unrecoverable loss. The default 100 ms MATLAB
service timer pumps messages and checks freshness. MATLAB must be able to dispatch
callbacks (`drawnow` in long-running application loops). Delete the stage to
release its timer; explicit `disconnect` is the normal asynchronous shutdown path.

The external Micro-Manager worker, its launcher, concrete IPC transport, controller
configuration and application/UI migration are not implemented by this client.
The worker must perform the hardware polling, relative-target resolution, limit
validation, settling, stop, command deduplication, ledger retention, client lease
renewal/recovery and hardware identity verification specified in the contract.
No client method calls Micro-Manager in the MATLAB process. Until a worker transport
is supplied, the object can only be exercised with synthetic messages.

## Worker message schema

Every post-handshake message includes `SessionID`. A new session is accepted only
through a `Handshake` tied to an outstanding `connect` command. The transport must
validate worker identity/configuration before setting `Validated=true`. The worker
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
