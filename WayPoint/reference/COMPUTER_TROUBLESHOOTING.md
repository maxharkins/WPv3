# Acquisition computer troubleshooting

Occasional Windows issues and operator workarounds for this computer.
Recorded on 2026-12-03 for infrequent reference.

## Chrome or Edge fails to open

The operator reports that stopping the following processes has restored browser
startup on this computer. Run these commands manually in PowerShell, then reopen
the browser:

```powershell
Get-Process -Name nview*,nwiz* -ErrorAction SilentlyContinue | Stop-Process -Force
Get-Process -Name chrome,msedge,ChatGPT -ErrorAction SilentlyContinue | Stop-Process -Force
```

Save work first: the second command forcibly closes Chrome, Edge, and ChatGPT,
including any open windows. These commands are a recorded workaround; the cause
of the startup problem has not been confirmed.

## High disk usage

The operator has observed heavy disk usage from **Dell Tech Hub** and
**MsMpEng** (Microsoft Defender Antivirus), and reports manually ending those
processes as a workaround.

Check Task Manager's **Disk** column to identify the process currently responsible.
The exact Dell Tech Hub executable/service name and the commands previously used
to stop these processes have not been recorded. MsMpEng is an antivirus process;
stopping it can interrupt protection and Windows may prevent it or restart it.

Keep these notes as manual troubleshooting reference; they are not part of
WayPoint startup or acquisition workflows.

## Scientifica PMT callback/timeout storm — 2026-12-07

Update: the experimental PMT driver patch was reverted after a `SOURCE`
timeout put the Above Stage PMTs into an error state. Restart MATLAB and
ScanImage to load the restored driver; changing the file alone does not
replace a class already loaded in MATLAB. Do not use
`wpRecoverPmtCommunication` with the restored driver: it requires the patch.
The original callback/timeout storm may still recur. The notes below describe
the earlier investigation, not the currently installed driver.

Observed: `BytesAvailableFcn` disabled after a callback interruption, repeated
`PMTController/TimeoutFcn` callbacks, and growing status queues (over 400
requests). These callbacks interrupted ablation pause handling and UI cleanup.
This is distinct from stage-service connectivity; a telemetry wait alone does
not identify which component stalled.

Immediate retry-loop stop, at the MATLAB prompt after stopping acquisition:

```matlab
tPmt = timerfindall('Name','Scientifica MDU: Async Cmd Timout Timer');
stop(tPmt);
```

This does not turn PMTs off or restore their communication. PMT recovery is
separate from ablation: Start and pause boundaries do not require PMT serial
communication. Background ScanImage callbacks can still interrupt MATLAB.

The local ScanImage sandbox Scientifica driver was backed up and patched:
status polling is bounded, receive callbacks do not flush input, pending state
is established before writes, reentrant replies are serialized, and timeouts
clear uncertain requests and report a fault instead of sleeping/retrying.
Deinitialization clears the old queue without replay. Diagnostic file tracing
is opt-in via `ScanImage/ScientificaPmtTraceEnabled` (default false).

With ScanImage idle and no WayPoint scan running:

```matlab
wpRecoverPmtCommunication
```

This uses the currently running app, invokes normal controller reinitialization,
waits for its status replies, and rejects an unloaded patch or unresolved fault.
It does not call stage moves, acquisition, or PMT power/gain setters. Verify the
actual detector state in ScanImage afterward. The source backup is beside
`ScanImage (Sandbox)/+dabs/+scientifica/PMTController.m` with a
`.before-wp-queue-fix-...bak` suffix. Offline exact-method queue, startup-guard,
recovery, and Start/Pause/Resume/Cancel tests passed; live recovery still needs
operator execution and verification.
