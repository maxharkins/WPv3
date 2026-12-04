# Z-Fast API for WPv3 / ScanImage

## Optional WayPoint Scientifica driver for ScanImage 2023

`waypointz.Scientifica` runs `wpZWorker.ps1` as a child of the ScanImage MATLAB
session. Its redirected pipes carry move requests, position readback and results.
Closing ScanImage or losing the parent pipe stops active motion before closing
the port, when the controller is reachable. Existing ScanImage motor calls still
use sample-space transforms and ScanImage limits above the adapter. The worker
also checks the controller's limit switches and a separately configured envelope
in raw controller steps. It keeps the controller's configured speed and acceleration.

```mermaid
stateDiagram-v2
    [*] --> Connecting
    Connecting --> Ready: Identity, idle, limits and position verified
    Ready --> Checking: Move ID and absolute Z received
    Checking --> Moving: Envelope and controller checks pass
    Checking --> Fault: Rejected or controller state unknown
    Moving --> Verifying: Controller idle
    Verifying --> Moving: Target still unconfirmed
    Verifying --> Ready: Fresh idle at target after settling
    Moving --> Stopping: Stop or session closes
    Verifying --> Stopping: Stop or session closes
    Stopping --> Ready: Operator stop confirmed
    Stopping --> Offline: Session closed
    Moving --> Fault: Timeout, limit fault or serial error
    Verifying --> Fault: Timeout, limit fault or serial error
    Stopping --> Fault: Stop unconfirmed
    Fault --> Connecting: Explicit reinitialization
```

Only a successful result for the submitted move ID releases a blocking move.
An idle report at the original Z does not release a nonzero move. The serial
worker attempts Stop on an uncertain outcome and never retries `ABS` automatically.
Controller position readback and optical settling need separate validation.

### Offline verification

Run `testZWorker.ps1` in PowerShell from this folder. In a separate MATLAB
session, add this folder to the path and run `testScanImageZAdapter(scanImageRoot)`
with the local ScanImage 2023 installation directory. Both use
`wpZWorker.simulator.json` and avoid opening COM8.

### Instrument commissioning

Keep the production MDF intact. In a separate ScanImage installation copy,
run `installScanImageZGuard.ps1 -ScanImageRoot <copy>` and restart MATLAB.
The guard adds two conditional rethrows for this adapter in `Motors.moveAxes`
so a failed driver move unwinds the native stack transition before exposure.
The installer saves the original `Motors.m` alongside the edited copy.
Hardware mode requires this guard.

Use a separate MDF copy to test the driver. Add `movement/zfast` to MATLAB's
path **before** ScanImage starts. In the MDF copy, replace the complete
`dabs.scientifica.Motion2 (Z Motor)` section with the single heading
`%% waypointz.Scientifica (Z Motor)`. Retain the original `motorXYZ`,
`motorAxisXYZ`, and `scaleXYZ` entries, including axis 3 and scale −1.
Select the original MDF and original ScanImage installation for stock operation.

Set `WAYPOINT_Z_CONFIG` in MATLAB to the absolute path to a local JSON file.
Use `mode` set to `hardware`, `port` set to `COM8`, and `version` set to the
exact independently verified 3.x controller `VER` reply. Set integer
`minSteps`, `maxSteps`, `maxMoveSteps` and `settleMs` from the rig's commissioned
travel envelope, safe step size and measured optical settling. The simulator
values are synthetic. Set `idleLimitReply` to the hexadecimal `LIMITS` reply
verified away from the end switches on the installed controller. The worker
faults when it sees a different reply, including at a physical endpoint.
Confirm the controller's coordinate origin, sign, 100
steps/µm, and protocol replies on this installed firmware. Physical joystick
motion and controller zeroing must be excluded while making software moves.

With adequate objective clearance, verify Stop and fault handling with a
stationary target before running a specimen. Confirm that native stacks and
WayPoint both halt before the next exposure on an unsuccessful Z move. Measure
async return, dispatch, idle at target, and first stable frame independently.
The simulator cannot establish the microscope's timing, limits or frame stability.

## Existing MATLAB helper

This module provides a Z-only motion API that reuses existing ScanImage objects (`hSI` / `hSICtl`) and does not open a second serial connection.

## WPv3 Integration (No `WP.mlapp` edits)

- WPv3 movement/scanning code calls `moveZaxis_fast(...)` directly.
- `hWP.hStage.Position(3)` is synchronized from measured/tracked Z during stage moves and scan execution.
- This keeps app state consistent without adding methods to `WP.mlapp`.
- During scanning, WPv3 re-anchors Z at startup, first layer per tile, and periodic/large-step checkpoints.

## Sample vs Axes

- `Frame='sample'`: Uses ScanImage sample-space coordinates (`hSI.hMotors.samplePosition(3)`), i.e. relative/sample coordinates.
- `Frame='axes'`: Uses controller-axis coordinates (`hSI.hMotors.axesPosition(3)`), i.e. absolute mapped motor-axis coordinates.

## Function Signature

```matlab
out = moveZaxis_fast(hSI_or_hSICtl, zValue, ...
    'Type', 'relative|absolute', ...
    'Frame', 'sample|axes', ...
    'QueryBefore', false, ...
    'QueryAfter', false, ...
    'Blocking', true, ...
    'PollInterval', 0.005, ...
    'Timeout', 5)
```

## Options and Defaults

- `Type` (default: `'relative'`)
- `Frame` (default: `'sample'`)
- `QueryBefore` (default: `false`)
- `QueryAfter` (default: `false`)
- `Blocking` (default: `true`)
- `PollInterval` (default: `0.005` seconds)
- `Timeout` (default: `5` seconds)

Behavior:

- `Type='relative'`: `zTarget = currentZ + zValue`
- `Type='absolute'`: `zTarget = zValue`
- `QueryBefore=true`: forces `hMotors.queryPosition([false false true], true)` before reading `zBefore`
- `QueryAfter=true`: forces `hMotors.queryPosition([false false true], true)` before reading `zAfter`
- `Blocking=true`: waits for move completion by polling `queryMoving()`
- `Blocking=false`: sends move command and returns immediately
- Fast no-op optimization: when input is a WP-style wrapper with
  `hStage.Position(3)`, `Frame='sample'`, and target equals cached stage Z,
  the function returns immediately (no move command) when both query flags are false.

## Copy/Paste Examples

Relative sample blocking:

```matlab
out = moveZaxis_fast(hSI, 100.00, ...
    'Type','relative', ...
    'Frame','sample', ...
    'Blocking',true, ...
    'QueryAfter',true);
```

Absolute sample blocking:

```matlab
out = moveZaxis_fast(hSI, 2500.0, ...
    'Type','absolute', ...
    'Frame','sample', ...
    'Blocking',true, ...
    'QueryAfter',true);
```

Relative axes non-blocking:

```matlab
out = moveZaxis_fast(hSI, 50.0, ...
    'Type','relative', ...
    'Frame','axes', ...
    'Blocking',false);
```

`hSICtl` usage:

```matlab
out = moveZaxis_fast(hSICtl, 100.00, ...
    'Type','relative', ...
    'QueryBefore',false, ...
    'QueryAfter',true);
```

## Exact Call Requested

```matlab
out = moveZaxis_fast(hSI, 100.00, ...
    'Type','relative', ...
    'QueryBefore',false, ...
    'QueryAfter',true);
```

## Failure Modes

- Invalid SI handle (`hSI` / `hSICtl` / wrapper cannot be resolved)
- Missing Z motor mapping (`hMotorXYZ{3}` / `motorAxisXYZ(3)` invalid)
- Move already in progress (`queryMoving()` true at command start)
- Timeout while waiting for completion (`Blocking=true`, `Timeout` exceeded)

## Minimal Validation Workflow

With ScanImage open:

```matlab
z0 = hSI.hMotors.samplePosition(3);

out1 = moveZaxis_fast(hSI, 200, 'Type','relative', 'Frame','sample', 'QueryAfter',true);
out2 = moveZaxis_fast(hSI, z0, 'Type','absolute', 'Frame','sample', 'QueryAfter',true);

disp(out1)
disp(out2)
```

Expected:

- `out1.deltaActual` close to `+200`
- `out2.zAfter` close to `z0`
