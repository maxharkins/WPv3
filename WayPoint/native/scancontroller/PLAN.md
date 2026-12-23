# WayPoint microscope scan controller

[Planning brief](https://chatgpt.com/space/page_07d63088ec208191ab14cfc5d515b3ca)

WayPoint should run arbitrary microscope scans with ScanImage closed. MATLAB plans the job and stays responsive while a separate process controls stage motion, both galvos and the Pockels cell.

## Implementation status (2026-12-22)

Windows builds, persistent simulated scan/stage processes, versioned bounded control messages, correlated stage confirmations, reconnect/pause/resume behavior, a bounded preparation thread, MATLAB TCP client/UI, and graphics-free representative-plan geometry export are implemented. The representative 160-layer job completes in offline simulation. See [README.md](README.md) for commands and validation.

The dedicated DAQ writer/ledger and direct NI-DAQmx adapter are implemented and compile against this PC's installed headers. The combined standalone stage owner and isolated XY/Z adapters are implemented and tested with simulated devices. The installed NI bindings load successfully without creating tasks. These modules are not yet connected to the scan sequencer: the runnable scan service still simulates output.

Remaining work includes that integration, a calibrated immutable machine/job manifest, hardware-mode UI and physical fault/timing tests. The operator captured the live numeric session with `wpCaptureControllerMachine(hWP)`. It resolves Z to controller µm = 14510.88 − sample Z µm, but XY was disconnected and supplies no valid coordinate reference. Physical blanking, clock alignment, slew/settling and crash behavior are still unverified. See the README for the precise module status and input blockers.

## In scope

- Finish planning and save the complete job before Start Scan. Preserve WayPoint’s existing paths, beam masks, XYZ targets and order. Send start, pause, resume and cancel commands asynchronously.

- At scan start, a new XY waypoint or resume, confirm both XY and Z. For consecutive layers at the same XY waypoint, request only the next Z and wait only for that move’s Z confirmation. Keep the beam blank during commanded motion.

- During each Z move, use the blank samples to position the galvos at the next layer’s start. Keep the Pockels cell at calibrated minimum until the matching Z confirmation, galvo settling and data readiness all allow the next layer.

- The stage controller owns the XY and Z connections throughout the session, including pauses. WayPoint subscribes directly to stage positions and sends manual commands directly to the stage controller. The scan controller keeps the planned target separately.

- During exposure, report positions without raising a movement error, pausing, cancelling or correcting the stage solely because a reading changed. Within a stack, assume XY remains stationary.

- Keep the DAQ generating synchronized samples continuously across layers and stage moves. Minimize the time from verified arrival to the next exposure while preserving reliable output. There is no fixed deadline.

- Stream multi-gigabyte saved jobs on the 32 GB microscope PC. Use a few gigabytes of RAM to prepare minutes of output ahead of playback. Keep memory use bounded for a 10 GB plan or a layer larger than the cache.

- On pause, play the minimum-power tail, stop the DAQ sample clock, and allow manual stage moves after verified standstill. On resume, rearm output at minimum power, restore full XYZ, then restart the interrupted layer or advance past a completed layer. Cancel ends the job.

- If WayPoint disconnects or unexpectedly closes while the controller is healthy, finish the active layer and pause before the next move. Wait for the operator to reconnect and resume.

- Warn the operator when a recoverable data shortage interrupts exposure. Identify the source and restart that layer from the beginning after recovery. Allow three automatic retries per layer. If the third retry is interrupted, pause and warn the operator.

- Capture the required machine settings and calibrations in a standalone configuration. The controller connects to the hardware directly.

- Run the DAQ controller as a separate module inside `ScanController.exe`. The writer runs on its own thread and reads prepared waveform blocks directly from the process’s memory.

## Continuous playback design

**Start with a new execution process.** The operator reports frequent crashes and slow playback. Keep WayPoint’s tool paths and use the old executor only to identify hardware details to verify.

### Control and reconnection

**Separate the display from motion confirmation.** WayPoint receives measured position, measurement time, validity and coordinate reference directly from the stage controller. It can show the last known position with a stale indicator. Position messages never release a layer for exposure.

**During a stack.** The operator leaves the controls alone during ablation. XY readings are informational. A real displacement may persist through the remaining layers at that waypoint. The next planned XY move or resume restores the intended XY. Explicit hardware faults and operator stop requests remain separate events.

**Controller ownership.** The stage controller accepts WayPoint jogs while idle or paused. It grants the scan controller exclusive command authority during positioning and playback. Reject manual requests during a scan rather than queuing them for later. Keep both device connections alive independently of MATLAB.

**Example.** The operator pauses after layer 37 and moves the stage with a joystick. WayPoint shows the new measured position. Resume requests the saved physical target for layer 38. The stage controller must reconfirm the coordinate reference and fresh XYZ arrival before exposure. If the reference is lost, block automatic movement until the reference is restored.

**Pause and cancel.** On a manual pause, revoke any future layer release and request a controlled stop. An XY move already in progress may finish; do not dispatch another move. Report “pausing” until blank output and stage standstill are established. Release scan motion authority for manual jogs only then. Store the next layer if completion was verified, otherwise mark the current layer interrupted. Cancel follows the stop path and clears the resume point.

**Distinguish a stop request from a completed stop.** Keep the maximum committed playback time bounded throughout exposure. Characterize the delay from stop request to minimum output under load. A queued blank cannot guarantee immediate extinction. If output state is unknown, report a fault and do not authorize a move or retry.

### Pause and resume sequence

1. **Accept Pause.** WayPoint receives an acknowledgement and displays “Pausing.” The scan controller revokes the current attempt’s permission to submit further exposure and rejects any late release events. The DAQ writer stops appending scan samples and accounts for samples already committed.

2. **Reach a verified idle point.** While output tasks remain healthy, follow the committed samples with minimum-power samples. Use the validated clock position to confirm that the blank tail played. If an XY move is active, let it finish and verify standstill; request a stop for an active Z move and verify standstill. Do not start another move. If the move or standstill cannot be verified, remain blank and report a fault rather than releasing manual control. The stage controller keeps both hardware connections and continues publishing position.

3. **Record the resume point.** If the whole layer played, store the next layer. If only part played, mark the current layer interrupted. Publish “Paused” and allow stage jogs after blanking and standstill are established. Cancel takes precedence and clears the resume point.

4. **Resume on explicit request.** Reacquire stage motion authority. Rearm the synchronized DAQ tasks at minimum power while the stage returns to the saved target. Wait for full XYZ confirmation, healthy synchronization and prepared data before exposure. Resume at the first sample of the required layer. Use a new attempt identifier so stale completions cannot authorize exposure.

**Stop the sample clock while paused.** Wait for the calibrated minimum-power tail to play, then stop output generation. Publish “Paused” only after this sequence and verified stage standstill. Commissioning must verify the output remains at the calibrated minimum while idle. This applies to manual pause, pause after UI loss and pause after exhausting automatic retries. Ordinary Z moves and waits for a recoverable shortage keep the clock running. [NI guidance on retained analog outputs](https://knowledge.ni.com/KnowledgeArticleDetails?id=kA00Z000000fzBMSAY).

**On loss of WayPoint, finish only the active layer.** Once the controller detects a disconnect, it must admit no new exposure or retry. If a layer is playing and playback remains healthy, finish it, verify the blank tail and record its completion. If the last layer finishes, mark the job complete.

**Between layers, stay blank.** If an XY move is underway, allow it to finish and verify standstill; stop an active Z move and verify standstill. Do not dispatch another move. If standstill cannot be verified, report a fault and do not release manual control. If the active attempt cannot finish because of a shortage, mark the layer incomplete and suppress automatic retries while disconnected. A hardware fault still takes priority.

**On reconnect, show the controller’s state.** Display the job, last completed layer, resume target and any warnings. Reconnection alone triggers no motion. Resume restores and confirms the full XYZ target before exposure. A completed layer advances to the next layer. An interrupted layer starts over.

### Proposed processes and connections

**Process boundaries.** `StageController.exe` owns the device adapters. `ScanController.exe` owns job sequencing and contains the DAQ module. No additional process or interprocess waveform transfer is needed. If the scan process crashes, its DAQ thread also stops. The fault tests below cover that case.

**WayPoint ↔ Stage Controller.** Use a direct subscription for measured XYZ plus a command channel for manual moves. Give each subscriber a bounded queue that retains only the latest position per axis, with separate measurement times. Send a snapshot on reconnect. If MATLAB stops reading, discard superseded display updates without delaying any stage work.

**WayPoint ↔ Scan Controller.** Send a saved job reference, start, pause, resume and cancel. Receive job state, progress, warnings and command results. On reconnect, fetch a snapshot and any missed warnings. Never resend a move or start a job merely because the connection reopened.

**Scan Controller ↔ Stage Controller.** Keep a dedicated control connection for scan ownership, move commands, confirmations and faults. Route XY and Z device calls independently. Start and resume require both confirmations. A normal Z step dispatches no XY operation and acquires no XY lock. No UI callback participates in this exchange.

**Proposed transport.** Keep local connections open over loopback TCP. Encode small versioned control messages as length-limited, newline-delimited JSON. Keep waveform data in the scan process. Use separate nonblocking queues for display and command traffic. [MATLAB supports callback-based TCP reads](https://www.mathworks.com/help/matlab/ref/tcpclient.configurecallback.html). Limit redraw frequency independently of hardware polling.

**Validate each result.** Assign a stage session and coordinate reference when connecting. Each scan move carries a run ID, attempt, move ID, requested axes and absolute target in µm. Accept a completion only for the current session, reference, move and requested axes. An acknowledgement means the command was accepted. A completion requires settled hardware feedback. Ignore stale and duplicate results. On an ambiguous timeout, remain blank and resolve the command status before any retry.

### How large jobs reach the DAQ

**Use the existing saved plan first.** Check a representative file against the finished plan for tile and layer order, coordinates and units, beam states and scan settings. Confirm that the controller can read it sequentially and seek to a layer without loading the whole job. Change only the save format if the current file lacks required information or cannot sustain playback.

**Index layers if needed.** A separate index of file offsets could support direct access on resume while keeping the original plan intact. Use offsets that support files larger than 4 GB. Keep playback checkpoints separate from the saved plan.

**Proposed Start Scan handoff.** WayPoint supplies a reference to the completed file, a job identifier and the selected settings or manifest. The scan controller owns its read handle. Before motion, check that the file is finalized, its version and settings are supported, the stage reference and calibration match, and the initial read-ahead is ready. If the format supports it, validate block integrity as data enters the cache and before it reaches the writer. Keep the file and plan settings fixed for the duration of the job.

**Format to verify.** The repository has a text export in `Stacks.exportScanPaths` with tile and Z headers and an optional travel flag. That code can emit a missing Z as NaN or write a default travel flag without valid metadata. The current scan path in `wpPrepareScanPlan.m` stores explicit per-segment beam masks and execution settings. Confirm which saved format the microscope PC uses and how it preserves those fields. An ambiguous mask or coordinate must fail validation. Use a small known-good job to compare decoded order, coordinates and masks with the source plan before benchmarking a large file.

**Read ahead within a memory budget.** A proposed C++ process reads blocks sequentially and expands them into a fixed pool of synchronized output blocks. Keep sampling phase and beam delay aligned across block boundaries. Prepare the start of the next layer while the current layer plays. Disk reads, logging and MATLAB callbacks run separately from DAQ refills.

**Proposed playback budget.** Start with a 4 GB buffer budget. Use up to 3 GB for prepared waveforms and 1 GB for input, decoding, working blocks and DAQ buffers. Count copies against the budget. Check available physical memory before starting and leave headroom for Windows, MATLAB and driver overhead. Keep filling the cache during playback. Start once the measured minimum reserve is ready.

**How much time fits.** At 250,000 samples per second per channel, three 64-bit channels use 6 MB/s. A 3 GB waveform cache holds 500 seconds of output. At 1 million samples per second per channel, it holds 125 seconds. These decimal estimates exclude metadata and assume packed samples. Measure the actual reserve in seconds of ready output.

**Keep the DAQ queue short near moves.** Prefetch future layers in RAM. Submit exposure samples only for the confirmed layer, and treat accepted writes as committed. Generate blank holds separately so a slow move does not consume the cached paths. Disable regeneration to prevent automatic replay. [NI explains how output buffering affects latency](https://knowledge.ni.com/KnowledgeArticleDetails?id=kA00Z0000019Mg6SAE&l=en-US).

### DAQ module design

**One writer owns the output tasks.** The execution engine sends short commands to arm, release a specific layer attempt, blank, or stop. The DAQ module reports playback progress, layer completion, blank output status and faults. Disk access, waveform preparation, stage calls and logging run outside the writer thread.

**Move references through the queue.** The producer fills reusable blocks with synchronized X, Y and Pockels samples. A descriptor identifies the job, tile, layer, attempt, first sample and valid sample count. Once published, a block is read-only until the writer releases it. A delayed block from an old attempt cannot start a new attempt. A block may be submitted in smaller writes without changing the underlying sample grid.

**Separate readiness from permission.** A prepared layer can sit in RAM for minutes. The writer needs a matching release from the execution engine to submit any command that could transmit light, including an advanced Pockels command. A pause or cancel revokes future releases. Samples already accepted by the DAQ still need to be accounted for.

**Track committed samples on both boards.** Count the samples accepted by each task separately. Advance the common committed position only for matching writes. A short or asymmetric write is a fault. Never retry the whole block blindly. Use a validated shared-clock counter to estimate the current output position. Treat a lost counter reference, inconsistent clocks or a task error as a fault.

**Control the blank backlog.** During blank output, the time already committed is approximately the number of accepted samples still ahead of the measured clock position divided by the sample rate. Refill only when the remaining time falls below a measured threshold. Recheck pending commands before adding each short blank block. Size the threshold from measured worst-case refill delays under CPU and disk load plus margin.

**Detect the layer boundary.** Record the absolute sample index just after the final blank guard. Report layer completion only after clock progress reaches that boundary, both output tasks remain healthy and the configured blanking checks pass. [NI warns that the generated-sample count can include data still awaiting output](https://www.ni.com/en/support/documentation/supplemental/18/sampling-terminology-for-ni-daqmx-and-traditional-ni-daq--legacy.html).

### Same-tile transition from layer 37 to layer 38

1. Stream layer 37 with a shared hardware clock. Prepare layer 38 in RAM. End layer 37 with calibrated minimum-power samples and a guard interval.

2. When the hardware has passed the guard and blanking checks pass, send `MoveZ` for layer 38 to the stage controller. [NI transfer events](https://www.ni.com/en/support/documentation/supplemental/21/getting-started-with-daqmx-daqmx-events.html) report samples reaching the device and can precede physical output.

3. While Z moves, use the shared sample clock to play a blanked galvo transition to the start of layer 38. Limit the mirror command to the validated travel and slew envelope. Start the settling interval at the actual output of the last positioning sample. Hold at the new start with the Pockels cell at minimum as long as needed.

4. The stage controller sends `ZConfirmed` directly to the scan controller. Release layer 38 once the matching Z confirmation has arrived, the galvos have settled, the data is ready and the run still permits exposure. No XY stage query or UI acknowledgement is involved. Keep all previously committed output in order.

**Example timing.** At 250,000 samples per second per channel, 1,250 blank samples still pending at confirmation add 5 ms before the next block starts. Blanks held only in RAM add no playback time. This example excludes galvo settling and beam timing.

**Preserve beam timing.** Only guaranteed minimum-power samples may overlap Z motion. Keep the calibrated lead between the first power command and the planned galvo trajectory. Place both after the release conditions pass. If the next start is unavailable, continue blank output until it can be positioned and settled. [ScanImage distinguishes mirror travel time from beam lead](https://docs.scanimage.org/Tab%2BReference%2BGuide/Scan.html).

| First event | Controller response | Earliest release |
| --- | --- | --- |
| Mirrors settle | Hold the new start at minimum power. | Matching Z confirmation and data ready. |
| Z settles | Finish the blank galvo move and settling interval. | Mirrors settled and data ready. |
| Both settle before data is ready | Keep streaming blank holds from RAM. | Prepared data available. |
| Pause, cancel, timeout or fault | Invalidate the release for this transition. | No automatic release from a late event. |

### Automatic recovery from a data shortage

**When a layer is interrupted, warn immediately.** Identify the job, tile, layer, attempt, component and operation that fell behind. Show the measured delay, remaining buffer time and original error code and message when available. Record the warning in WayPoint and the run log. If evidence only shows a late read, say so and leave its underlying cause unknown.

**Restart the full layer after recovery.** Keep generating blank samples, verify the beam is inhibited and confirm all previously committed scan samples have cleared. Refill from the start of the interrupted layer, recheck XYZ and output synchronization, and restart automatically. Warn that previously scanned regions may receive another exposure. Pause or cancel takes precedence over any pending retry.

**Allow up to four attempts per layer.** The original attempt and three automatic retries can each expose the same region. After the third unsuccessful retry, keep the beam inhibited and wait for the operator to resume or cancel. A wait for data before exposure starts does not consume a retry.

**Proposed fault boundary.** Automatic recovery requires a controlled transition to blank output while both DAQ tasks remain healthy. If an actual underrun, partial write, lost clock or unknown beam state makes playback uncertain, inhibit the beam and require operator review.

### What must be verified

**Memory and timing.** Play a saved job larger than available memory with a layer larger than the output pool. Track peak playback memory, the shortest remaining reserve, and typical, 99th percentile and worst observed delays from verified arrival to first exposure. Stress the CPU and disk. Use the smallest reliable reserve with a measured margin.

**Storage stalls.** Inject delays before and during exposure. Verify that a delay between layers extends blank output without replay. Interrupt one layer four times. Confirm three automatic restarts at the first sample, a warning for each interruption, and a pause after the fourth interruption with no further automatic exposure. Test pause and cancel during recovery.

**Loss of supervision.** Disconnect WayPoint mid-layer, during a move and while waiting to retry. Verify that no new layer or retry starts after detection. Reconnect and check the displayed target, then move the stage while paused and verify XYZ restoration on explicit resume.

**Position and timing tests.** Simulate delayed XY updates and a stalled UI subscriber. Verify that a Z step issues no XY command. Test Z first, mirrors first, simultaneous completion and delayed data. Inject stale confirmations, pause and cancel at each boundary. Check that no power-increasing command escapes early, including the lead samples. At a new tile and on resume, withhold XY confirmation and verify the beam command stays at minimum.

**Output timing.** Prior notes suggest a PCI-6110 for XY and a second board supplying the beam and clock. Verify both identities and the physical clock route. A spare counter may track actual clock edges. Confirm alignment with both analog outputs on a scope with the laser disabled. Clock edges alone cannot confirm optical blanking. See the [NI S Series manual, chapters 5 and 7](https://docs-be.ni.com/bundle/ni-611x-612x-613x-6143-features/raw/resource/enus/370781h.pdf).

**Use the installed hardware.** The operator reports that the Pockels cell is the only beam control. The controller can report “minimum power commanded” unless separate feedback confirms optical blanking. [ScanImage explains the limits of beam modulation](https://docs.scanimage.org/Concepts/Beams.html).

**Releasing control and commanding 0% are separate operations.** The local ScanImage copy explicitly calls `setPowerFraction(0)` before releasing the output in `BeamModulatorFastAnalog.m` (lines 116–121). Its abort handler also commands minimum power in `Beams.m` (lines 1248–1286). A controller crash can skip those calls. Test the actual DAQ output with the laser disabled during normal shutdown, process termination and clock loss. Verify the minimum-power voltage separately from the electrical response.

**Failure behavior on the installed DAQ.** The specific question is whether the analog output feeding the Pockels driver holds its last value, falls to the calibrated minimum or enters another state. [NI documents that a working device can retain its last output](https://knowledge.ni.com/KnowledgeArticleDetails?id=kA00Z000000fzBMSAY). Treat any uncertain beam state as a fault and resolve it before live operation. This proposal assumes no equipment changes.

**Machine profile.** Verify channel assignments, voltage limits, calibrated beam-off value and power curve, beam delay, galvo calibration, stage coordinates, travel limits and settling checks. Keep session origin separate from permanent calibration.

**Historical ScanImage settings.** Two local versions of `MP2000_2023.m` assign X and Y to Dev1 AO0 and AO1, galvo feedback to Dev2 AI10 and AI11, and the Pockels cell to Dev2 AO1. The modulation lookup table and scanner shutter list are empty. Check the active `MP2000_2023_RapidZ.m`, runtime calibration and physical hardware before relying on these assignments.

## Proposed implementation sequence

1. **Define the machine and job inputs.** Inspect a representative saved job and the active ScanImage profile. Record device identities, routes, calibration sources and coordinate transforms. Reject incomplete or incompatible inputs before moving hardware. Keep simulation available without a machine profile.

2. **Prove the transition in simulation.** Run two layers with a fake clock, deliberately delayed Z, galvo travel, and limited output buffers. Trace every accepted and clocked block. Verify uninterrupted output, correctly timed blanking and exactly one release per permitted layer.

3. **Build bounded playback.** Add indexed file reading, waveform preparation and the preallocated block pool. Compare paths, beam masks and sample timing across chunk boundaries, including a short final block. Run the large-job and storage-stall tests above.

4. **Connect the stage and scan processes.** Use separate XY and Z adapters behind one stage owner. Check the existing Micro-Manager XY setup and Scientifica Z interface against the installed controllers. Simulate delayed hardware replies, ownership changes and disconnects before driving either device.

5. **Integrate WayPoint.** Remove the scan-only startup dependency on live ScanImage objects in `initializeApp.m`. Connect to both processes independently, preserve the planner and verify manual moves, pause, reconnect, resume and cancel against simulated devices.

6. **Commission on the microscope PC.** With the laser disabled, verify the shared clock, all three analog output signals, galvo feedback where available, fault response and stage timing. Test the largest planned mirror jump and measure both cases in the transition table. Validate optical blanking separately under the lab’s controlled procedure before live operation.

### Measurements needed on the microscope PC

**Device timing.** Capture actual board models, clock routes, driver versions and the usable feedback channels. Select the completion signal only after comparing it with measured outputs. Confirm the stage’s settled indication against device readback. If the timing signals cannot establish the layer boundary, keep hardware exposure disabled.

**Performance.** Measure the time from layer end to move dispatch, Z motion and confirmation, galvo motion and settling, committed blank time, and the first permitted command for the next layer. Report the total elapsed time directly because the two motions overlap. Set queue thresholds from these measurements under load.

## Deferred

Detecting and responding to uncommanded motion during exposure is future work. Revisit it if the assumption of a stationary stage changes.

## Out of scope

XY verification and correction between layers at the same waypoint. Routine position reporting remains active.

Scan planning, including slicing, stage placement, path generation, path ordering and planner memory use. Only the way WayPoint saves the finished plan may change if playback requires it.

Resuming at the interrupted point within a layer is a possible future upgrade. Image acquisition and control of ScanImage during scans are also out of scope.
