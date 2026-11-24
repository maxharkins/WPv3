param([switch]$Motion)
$ErrorActionPreference = 'Stop'
# Hardware benchmark only, not the production service. Does not change settings.
$outDir = Join-Path $PSScriptRoot 'results'
$null = New-Item -ItemType Directory -Force -Path $outDir
$logPath = Join-Path $outDir ((Get-Date -Format 'yyyyMMdd-HHmmss') + '.jsonl')
$clock = [Diagnostics.Stopwatch]::StartNew()
$port = [IO.Ports.SerialPort]::new('COM5',9600,[IO.Ports.Parity]::None,8,[IO.Ports.StopBits]::One)
$port.ReadTimeout = 1000
$port.WriteTimeout = 1000
$anchor = @(8597,-2412) # First verified idle position, in reported micrometres.
$script:motionUncertain = $false
function Log($record) {
    $record | Add-Member -NotePropertyName t_ms -NotePropertyValue $clock.Elapsed.TotalMilliseconds
    $record | ConvertTo-Json -Compress -Depth 8 | Add-Content -LiteralPath $logPath
}
function Query([string]$command) {
    $start = $clock.Elapsed.TotalMilliseconds
    $port.Write($command + "`r")
    $reply = $port.ReadTo("`r").Trim()
    Log ([pscustomobject]@{type='serial';command=$command;reply=$reply;start_ms=$start;duration_ms=($clock.Elapsed.TotalMilliseconds-$start)})
    if ($reply -match '^E') { throw "Controller error for ${command}: $reply" }
    return $reply
}
function Position {
    $reply = Query 'PS'
    if ($reply -notmatch '^(-?\d+),(-?\d+)$') { throw "Invalid position: $reply" }
    $xy = @([int]$Matches[1],[int]$Matches[2])
    if ([Math]::Abs($xy[0]-$anchor[0]) -gt 1500 -or [Math]::Abs($xy[1]-$anchor[1]) -gt 1500) {
        throw 'Position exceeded conservative 1.5 mm benchmark boundary'
    }
    return ,$xy
}
function Status {
    $reply = Query '$,S'
    if ($reply -notmatch '^[0-3]$') { throw "Invalid XY status: $reply" }
    return [int]$reply
}
function RunMove([int]$dx,[int]$dy,[bool]$interrupt=$false) {
    if ([Math]::Abs($dx) -gt 1000 -or [Math]::Abs($dy) -gt 1000) { throw 'Target exceeds 1 mm test boundary' }
    if ((Status) -ne 0) { throw 'Stage not idle before move' }
    if ((Query 'LMT') -ne '00') { throw 'Active hardware limit before move' }
    $before = Position
    $tx = $anchor[0]+$dx; $ty = $anchor[1]+$dy
    $start = $clock.Elapsed.TotalMilliseconds
    $script:motionUncertain = $true
    $ack = Query "G,$tx,$ty"
    if ($ack -ne 'R') { throw "Unexpected movement acknowledgement: $ack" }
    $ackMs = $clock.Elapsed.TotalMilliseconds-$start
    $stopAt = $null; $stopAck = $null
    if ($interrupt) {
        Start-Sleep -Milliseconds 30
        $stopAt=$clock.Elapsed.TotalMilliseconds
        if ((Query 'I') -ne 'R') { throw 'Unexpected stop acknowledgement' }
        $stopAck=$clock.Elapsed.TotalMilliseconds-$stopAt
    }
    $firstChange = $null; $firstBusy = $null; $idleAt=$null; $previousXY=$null; $stable=0
    do {
        if ($clock.Elapsed.TotalMilliseconds-$start -gt 5000) { throw 'Move completion timeout' }
        $xy = Position
        $sampleAt=$clock.Elapsed.TotalMilliseconds
        if ($null -eq $firstChange -and ($xy[0] -ne $before[0] -or $xy[1] -ne $before[1])) { $firstChange=$sampleAt-$start }
        $status = Status
        if ($status -ne 0 -and $null -eq $firstBusy) { $firstBusy=$clock.Elapsed.TotalMilliseconds-$start }
        $atTarget=([Math]::Abs($xy[0]-$tx) -le 2 -and [Math]::Abs($xy[1]-$ty) -le 2)
        $same=($null -ne $previousXY -and $xy[0] -eq $previousXY[0] -and $xy[1] -eq $previousXY[1])
        if ($status -eq 0 -and ($atTarget -or ($interrupt -and $same))) {
            if ($null -eq $idleAt) { $idleAt=$clock.Elapsed.TotalMilliseconds }
            $stable++
        } else { $stable=0; $idleAt=$null }
        $previousXY=$xy
    } while ($stable -lt 2)
    $script:motionUncertain=$false
    if ((Query 'LMT') -ne '00') { throw 'Active hardware limit after move' }
    $result=[pscustomobject]@{type='move';target_offset_um=@($dx,$dy);start_xy_um=$before;end_xy_um=$xy;ack_ms=$ackMs;first_changed_position_ms=$firstChange;first_busy_ms=$firstBusy;first_idle_at_target_ms=($idleAt-$start);confirmed_ms=($clock.Elapsed.TotalMilliseconds-$start);interrupted=$interrupt;stop_ack_ms=$stopAck;stop_to_first_idle_ms=$(if($null -ne $stopAt){$idleAt-$stopAt}else{$null})}
    Log $result
    $result | ConvertTo-Json -Compress
    Start-Sleep -Milliseconds 100
}
try {
    $port.Open()
    if ((Query 'COMP') -ne '0' -or (Query 'RES,s') -ne '1' -or (Query 'SS') -ne '100' -or (Query 'ENCODER') -ne '3') { throw 'Configuration differs from verified setup' }
    if ((Status) -ne 0) { throw 'Stage is moving at benchmark start' }
    $initial=Position
    if ([Math]::Abs($initial[0]-$anchor[0]) -gt 2 -or [Math]::Abs($initial[1]-$anchor[1]) -gt 2) { throw 'Stage moved from the original anchor; no movement issued' }
    Log ([pscustomobject]@{type='session';anchor_um=$anchor;baud=9600;motion=[bool]$Motion;harness='PowerShell/.NET; not C++ or Python comparison';utc=[DateTime]::UtcNow.ToString('o')})
    foreach ($sample in 1..50) { $null=Position; $null=Status }
    if ($Motion) {
        RunMove 100 0
        RunMove 0 0
        foreach ($repetition in 1..3) {
            RunMove 1000 0; RunMove 0 0
            RunMove -1000 0; RunMove 0 0
            RunMove 0 1000; RunMove 0 0
            RunMove 0 -1000; RunMove 0 0
        }
        RunMove 1000 0 $true
        RunMove 0 0
    }
    Log ([pscustomobject]@{type='finished';position_um=(Position);status=(Status)})
    Write-Output "LOG: $logPath"
} catch {
    $failure=$_.Exception.Message
    if ($script:motionUncertain -and $port.IsOpen) {
        try { $port.Write("I`r") } catch { }
    }
    Log ([pscustomobject]@{type='fault';message=$failure;movement_uncertain=$script:motionUncertain;automatic_return_attempted=$false})
    throw
} finally {
    if ($port.IsOpen) { $port.Close() }
    $port.Dispose()
}
