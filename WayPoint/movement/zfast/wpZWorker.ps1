param([Parameter(Mandatory=$true)][string]$Config, [int]$SimulateLostReplyForMove = 0)

$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
$inputStream = [IO.StreamReader]::new([Console]::OpenStandardInput())
$clock = [Diagnostics.Stopwatch]::StartNew()
$port = $null
$pending = $null
$moveQueue = [Collections.Generic.Queue[object]]::new()
$motionPossible = $false
$simPosition = 0
$simTarget = 0
$simArrival = 0
$simIdleAt = 0
$failed = $false
$lastStatusIdle = $false
$limitReads = 0

function Publish($state, $id = 0, $position = $null, $detail = '', $requestMs = -1, $sampleId = 0, $motionOutcome = '') {
    [Console]::WriteLine((@{state=$state; id=$id; position=$position; detail=$detail;
        protocol=3; ms=$clock.ElapsedMilliseconds; requestMs=$requestMs;
        positionMs=$script:positionSampleMs; sampleId=$sampleId;
        moving=(-not $script:lastStatusIdle); motionOutcome=$motionOutcome} | ConvertTo-Json -Compress))
}

function Exchange([string]$command) {
    if ($configData.mode -eq 'simulator') {
        switch -Regex ($command) {
            '^VER$' { return '3.0' }
            '^LIMITS$' {
                $script:limitReads++
                if ($configData.simulateActiveLimit -and $script:limitReads -gt 1) { return 'DF' }
                return '00'
            }
            '^POS$' {
                if ($clock.ElapsedMilliseconds -ge $script:simArrival) { $script:simPosition = $script:simTarget }
                return "0 0 $script:simPosition"
            }
            '^S$' {
                if ($clock.ElapsedMilliseconds -lt $script:simIdleAt) { return '0' }
                return [string][int]($clock.ElapsedMilliseconds -lt $script:simArrival)
            }
            '^ABS 0 0 (-?\d+)$' {
                $script:simTarget = [int]$Matches[1]
                $script:simIdleAt = $clock.ElapsedMilliseconds + 25
                $script:simArrival = $clock.ElapsedMilliseconds + 85
                if ($SimulateLostReplyForMove -ne 0 -and $pending.id -eq $SimulateLostReplyForMove) {
                    throw 'Simulated loss of ABS reply after motion was accepted'
                }
                return 'A'
            }
            '^STOP$' {
                $script:simTarget = $script:simPosition
                $script:simArrival = 0
                return 'A'
            }
            default { throw "Unexpected simulated command $command" }
        }
    }
    $port.Write("$command`r")
    $replyBudgetMs=75
    if ($command -match '^(VER|POS|S|LIMITS)$') { $replyBudgetMs=250 }
    $until = $clock.ElapsedMilliseconds + $replyBudgetMs
    $reply = [Text.StringBuilder]::new()
    while ($reply.Length -lt 96) {
        $remaining = $until - $clock.ElapsedMilliseconds
        if ($remaining -le 0) { throw ("Z serial reply check failed at wpZWorker.Exchange ({0}): elapsed {1} ms >= timeout {2} ms" -f $command,($clock.ElapsedMilliseconds-$until+$replyBudgetMs),$replyBudgetMs) }
        $port.ReadTimeout = [int]$remaining
        try { $byte = $port.ReadByte() }
        catch { throw ("Z serial read failed at wpZWorker.Exchange ({0}): elapsed {1} ms, reply timeout {2} ms. {3}" -f $command,($clock.ElapsedMilliseconds-$until+$replyBudgetMs),$replyBudgetMs,$_.Exception.Message) }
        if ($byte -eq 13) { return $reply.ToString().Trim() }
        if ($byte -ne 9 -and ($byte -lt 32 -or $byte -gt 126)) { throw 'Invalid serial reply byte' }
        [void]$reply.Append([char]$byte)
    }
    throw 'Controller reply exceeded maximum length'
}

function Moving {
    $script:lastStatusIdle = $false
    $reply = Exchange 'S'
    if ($reply -notmatch '^\d{1,3}$') { throw "Invalid motion status $reply" }
    $script:lastStatusIdle = [int]$reply -eq 0
    return -not $script:lastStatusIdle
}

function Position {
    $script:positionSampleMs = $clock.ElapsedMilliseconds
    $reply = Exchange 'POS'
    if ($reply -notmatch '^([+-]?\d+)\s+([+-]?\d+)\s+([+-]?\d+)$') {
        throw "Invalid controller position $reply"
    }
    return @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
}

function CheckLimits([switch]$AllowActive) {
    $reply = Exchange 'LIMITS'
    if ($reply -notmatch '^[0-9A-Fa-f]{1,2}$' -or (-not $AllowActive -and [Convert]::ToInt32($reply,16) -ne $idleLimitByte)) {
        throw ("Controller limits unavailable or active ($reply); expected commissioned idle value {0:X2}" -f $idleLimitByte)
    }
}

function StopMotion {
    RequireAcknowledgement 'STOP'
    $until = $clock.ElapsedMilliseconds + 750
    while (Moving) {
        if ($clock.ElapsedMilliseconds -ge $until) { throw ("Z stop check failed at wpZWorker.StopMotion: elapsed {0} ms >= timeout 750 ms" -f ($clock.ElapsedMilliseconds-$until+750)) }
        Start-Sleep -Milliseconds 10
    }
    $script:motionPossible = $false
    return Position
}

function RequireAcknowledgement([string]$command) {
    $reply = Exchange $command
    if ($reply -cnotin @('A','0')) {
        throw "Unexpected reply to $command ('$reply')"
    }
}

try {
    $configData = Get-Content -LiteralPath $Config -Raw | ConvertFrom-Json
    $idleLimitByte = 0
    if ($configData.mode -notin @('simulator','hardware')) { throw 'Specify simulator or hardware mode' }
    foreach ($key in @('minSteps','maxSteps','maxMoveSteps','settleMs')) {
        $value = $configData.$key
        if ($null -eq $value -or $value -is [string] -or $value -is [bool] -or
            $value -ne [int]$value) { throw "Invalid integer configuration value $key" }
    }
    if ($configData.minSteps -ge $configData.maxSteps -or $configData.maxMoveSteps -le 0 -or
        $configData.settleMs -lt 0 -or $configData.settleMs -gt 5000) { throw 'Invalid Z envelope or settling time' }
    if ($configData.mode -eq 'hardware') {
        if ($SimulateLostReplyForMove -ne 0) { throw 'Simulated faults require simulator mode' }
        if ($configData.port -ne 'COM8' -or $configData.version -notmatch '^3\.\d+$') {
            throw 'Hardware mode requires COM8 and the verified 3.x controller version'
        }
        if ($configData.idleLimitReply -notmatch '^[0-9A-Fa-f]{1,2}$') {
            throw 'Set idleLimitReply to the verified interior LIMITS reply'
        }
        $idleLimitByte = [Convert]::ToInt32($configData.idleLimitReply,16)
        $port = [IO.Ports.SerialPort]::new($configData.port,38400,'None',8,'One')
        $port.ReadTimeout = 75
        $port.WriteTimeout = 75
        $port.NewLine = "`r"
        $port.Open()
        if ((Exchange 'VER') -cne $configData.version) { throw 'Controller version differs from configuration' }
    }
    if (Moving) { throw 'Controller moving at startup' }
    CheckLimits -AllowActive
    $position = Position
    if ($position[2] -lt $configData.minSteps -or $position[2] -gt $configData.maxSteps) {
        throw 'Initial position outside the commissioned Z envelope'
    }
    Publish 'ready' 0 $position
    $nextPoll = $clock.ElapsedMilliseconds + 50
    $nextIdlePoll = $clock.ElapsedMilliseconds + 50
    $read = $inputStream.ReadLineAsync()
    while ($true) {
        if ($read.IsCompleted -or ($null -eq $pending -and $moveQueue.Count -gt 0)) {
            $fromQueue=-not $read.IsCompleted
            if ($fromQueue) { $request=$moveQueue.Dequeue() } else {
                $line = $read.GetAwaiter().GetResult()
                if ($null -eq $line -or $line -ceq 'close') { break }
                $read = $inputStream.ReadLineAsync()
                $request = $line | ConvertFrom-Json
                $request | Add-Member -NotePropertyName receivedMs -NotePropertyValue $clock.ElapsedMilliseconds
            }
            if ($request.op -ceq 'sample') {
                if ($request.id -le 0) { throw 'Sample request requires a correlation ID' }
                if ($null -eq $pending) {
                    $moving = Moving
                    $position = Position
                    Publish $(if ($moving) {'busy'} else {'ready'}) 0 $position '' $request.receivedMs $request.id
                    $nextIdlePoll = $clock.ElapsedMilliseconds + 50
                } else { Publish 'sampleSkipped' 0 $null '' $request.receivedMs $request.id }
                continue
            }
            if ($request.op -ceq 'stop') {
                while ($moveQueue.Count -gt 0) { $cancelled=$moveQueue.Dequeue(); Publish 'stopped' $cancelled.id $null }
                $position = StopMotion
                if ($null -ne $pending) { Publish 'stopped' $pending.id $position }
                $pending = $null
                Publish 'stopAck' 0 $position '' $request.receivedMs $request.id
                continue
            }
            if ($request.op -cne 'move' -or $request.id -le 0 -or $request.z -ne [int]$request.z) {
                throw 'Invalid worker request'
            }
            if ($null -ne $pending) {
                if ($request.queue -eq $true -and $moveQueue.Count -lt 128) { $moveQueue.Enqueue($request) }
                else { Publish 'rejected' $request.id $null 'Z active or acquisition queue full' }
                continue
            }
            if (-not $fromQueue -and $moveQueue.Count -gt 0) {
                if ($request.queue -eq $true -and $moveQueue.Count -lt 128) { $moveQueue.Enqueue($request) }
                else { Publish 'rejected' $request.id $null 'Z acquisition queue full or manual command during queued acquisition' }
                continue
            }
            $pending = $request
            if (Moving) { throw ("Z idle-state check failed at wpZWorker main idle loop: controller busy=true, required false (state check, no timeout)") }
            CheckLimits
            $position = Position
            $z = [int]$request.z
            if ($position[2] -lt $configData.minSteps -or $position[2] -gt $configData.maxSteps -or
                $z -lt $configData.minSteps -or $z -gt $configData.maxSteps -or
                [Math]::Abs([long]$z-$position[2]) -gt $configData.maxMoveSteps) {
                Publish 'rejected' $request.id $position 'Move outside commissioned Z envelope or step limit'
                $pending = $null
                continue
            }
            if ($read.IsCompleted -and $request.queue -ne $true) {
                Publish 'stopped' $request.id $position
                $pending = $null
                continue
            }
            $anchor = $position
            if ($z -ne $position[2]) {
                $motionPossible = $true
                RequireAcknowledgement "ABS $($position[0]) $($position[1]) $z"
            }
            $deadline = $clock.ElapsedMilliseconds + 10000
            $atTargetSince = $null
            $nextPoll = 0
            $nextMovingSample = 0
            Publish 'dispatched' $request.id $position '' $request.receivedMs
        }

        if ($null -ne $pending -and $clock.ElapsedMilliseconds -ge $nextPoll) {
            $moving = Moving
            if ($clock.ElapsedMilliseconds -ge $deadline) { throw ("Z arrival check failed at wpZWorker main motion loop: elapsed {0} ms >= timeout 10000 ms; moving={1}, target steps={2}, anchor steps={3}" -f ($clock.ElapsedMilliseconds-$deadline+10000),$moving,$pending.z,$anchor[2]) }
            if ($moving) {
                $atTargetSince = $null
                # Read actual Z in the worker while MATLAB is streaming AO;
                # these snapshots never authorize or delay a layer transition.
                if ($clock.ElapsedMilliseconds -ge $nextMovingSample) {
                    $position = Position
                    if ($position[0] -ne $anchor[0] -or $position[1] -ne $anchor[1]) { throw 'Unexpected controller XY movement' }
                    Publish 'telemetry' 0 $position
                    $nextMovingSample = $clock.ElapsedMilliseconds + 50
                }
            }
            else {
                CheckLimits
                $position = Position
                if ($position[0] -ne $anchor[0] -or $position[1] -ne $anchor[1]) { throw 'Unexpected controller XY movement' }
                if ($position[2] -lt $configData.minSteps -or $position[2] -gt $configData.maxSteps) {
                    throw 'Controller stopped outside the commissioned Z envelope'
                }
                # An early idle reply at the original position cannot complete a nonzero move.
                $tolerance = [Math]::Min(10, [Math]::Max(0, [Math]::Abs([long]$pending.z-$anchor[2])-1))
                if ([Math]::Abs([long]$position[2]-$pending.z) -le $tolerance -and -not (Moving)) {
                    if ($null -eq $atTargetSince) { $atTargetSince = $clock.ElapsedMilliseconds }
                    if ($clock.ElapsedMilliseconds-$atTargetSince -ge $configData.settleMs -and -not $read.IsCompleted) {
                        $motionPossible = $false
                        Publish 'complete' $pending.id $position '' $pending.receivedMs
                        $pending = $null
                    }
                } else { $atTargetSince = $null }
            }
            $nextPoll = $clock.ElapsedMilliseconds + 10
        }
        if ($null -eq $pending -and $clock.ElapsedMilliseconds -ge $nextIdlePoll) {
            # Idle telemetry continues while MATLAB is blocked inside NI or
            # UI callbacks. Do not rely on a MATLAB timer to produce samples.
            $moving = Moving
            $position = Position
            Publish 'telemetry' 0 $position
            $nextIdlePoll = $clock.ElapsedMilliseconds + 50
        }
        if ($null -eq $pending) {
            [void]$read.Wait([int][Math]::Min(50,[Math]::Max(0,$nextIdlePoll-$clock.ElapsedMilliseconds)))
        }
        else { [void]$read.Wait([int][Math]::Min(10,[Math]::Max(0,$nextPoll-$clock.ElapsedMilliseconds))) }
    }
} catch {
    $failed = $true
    $detail = $_.Exception.Message
    $motionOutcome = 'unconfirmed'
    if ($motionPossible) {
        try {
            if ($null -ne $port) { $port.DiscardInBuffer() }
            $null = StopMotion
            $motionOutcome = 'stopped'
        }
        catch { $detail += " | Stop unconfirmed: $($_.Exception.Message)" }
    } elseif ($lastStatusIdle) {
        # No ABS is outstanding and the controller reported idle. In
        # particular, a preflight limit fault never dispatched this move.
        $motionOutcome = 'not_dispatched'
    }
    Publish 'fault' $(if ($null -eq $pending) {0} else {$pending.id}) $null $detail -1 0 $motionOutcome
} finally {
    try {
        if ($motionPossible -and -not $failed) { $null = StopMotion }
    } catch {
        $failed = $true
        Publish 'fault' 0 $null "Shutdown stop unconfirmed: $($_.Exception.Message)"
    } finally {
        if ($null -ne $port) { $port.Dispose() }
        $inputStream.Dispose()
    }
}
if ($failed) { exit 1 }
