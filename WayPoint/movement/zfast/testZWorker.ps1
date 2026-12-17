$ErrorActionPreference = 'Stop'
$info = [Diagnostics.ProcessStartInfo]::new()
$info.FileName = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
$info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File `"$PSScriptRoot/wpZWorker.ps1`" -Config `"$PSScriptRoot/wpZWorker.simulator.json`""
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.RedirectStandardInput = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
$process = [Diagnostics.Process]::Start($info)
$stderr = $process.StandardError.ReadToEndAsync()
$script:MovingSamples=0

function Expect([string]$state, [int]$id) {
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    do {
    $read = $process.StandardOutput.ReadLineAsync()
    $remaining=[int][Math]::Max(1,($deadline-[DateTime]::UtcNow).TotalMilliseconds)
    if ([DateTime]::UtcNow -ge $deadline -or -not $read.Wait($remaining)) { throw "Timed out awaiting $state" }
    $line = $read.Result
    if (-not $line) { throw "Worker exited awaiting $state. $($stderr.Result)" }
    $message = $line | ConvertFrom-Json
    if ($message.state -eq 'telemetry' -and $message.moving) { $script:MovingSamples++ }
    } while ($message.state -eq 'telemetry' -and $state -ne 'telemetry')
    if ($message.state -cne $state -or $message.id -ne $id) { throw "Expected $state/$id, got $line" }
    return $message
}

function Send($request) {
    $process.StandardInput.WriteLine(($request | ConvertTo-Json -Compress))
    $process.StandardInput.Flush()
}

try {
    $startup = Expect 'ready' 0
    if ($startup.protocol -ne 3) { throw 'Z worker protocol version mismatch' }
    Send @{op='sample';id=1}
    $sample = Expect 'ready' 0
    if ($sample.sampleId -ne 1 -or $sample.positionMs -lt $sample.requestMs) {
        throw 'Sample reply lacks correlated acquisition timing'
    }
    $idle = Expect 'telemetry' 0
    if ($idle.moving -or $idle.positionMs -lt $sample.positionMs) {
        throw 'Independent idle telemetry did not advance without MATLAB requests'
    }
    Send @{op='move';id=1;z=100}
    $dispatched = Expect 'dispatched' 1
    $complete = Expect 'complete' 1
    if ($complete.positionMs -lt $complete.requestMs -or $complete.requestMs -lt 0) {
        throw 'Completion reply lacks acquisition timing'
    }
    if ($complete.position[2] -ne 100 -or $complete.ms-$dispatched.ms -lt 85) {
        throw 'Move completed during pre-motion idle or returned the wrong target'
    }
    if ($script:MovingSamples -eq 0) { throw 'No live position telemetry was published during Z travel' }
    Send @{op='move';id=2;z=100}
    $null = Expect 'dispatched' 2
    $null = Expect 'complete' 2
    Send @{op='move';id=10;z=150;queue=$true}
    $null = Expect 'dispatched' 10
    Send @{op='move';id=11;z=200;queue=$true}
    $null = Expect 'complete' 10
    $null = Expect 'dispatched' 11
    $queuedComplete = Expect 'complete' 11
    if ($queuedComplete.position[2] -ne 200) { throw 'Queued Z moves did not preserve target order' }
    Send @{op='move';id=12;z=150;queue=$true}
    $null = Expect 'dispatched' 12
    Send @{op='move';id=13;z=100;queue=$true}
    Send @{op='stop'}
    $null = Expect 'stopped' 13
    $null = Expect 'stopped' 12
    $null = Expect 'stopAck' 0
    Send @{op='move';id=3;z=1001}
    $null = Expect 'rejected' 3
    Send @{op='move';id=4;z=0}
    $null = Expect 'dispatched' 4
    Send @{op='stop'}
    $null = Expect 'stopped' 4
    $null = Expect 'stopAck' 0
    Send @{op='move';id=5;z=-50}
    $null = Expect 'dispatched' 5
    $process.StandardInput.Close()
    if (-not $process.WaitForExit(2500)) { throw 'Worker stayed alive after owner pipe closed' }
    if ($process.ExitCode -ne 0 -or $stderr.Result.Length -gt 0) { throw $stderr.Result }
    $process.Dispose()

    $info.Arguments += ' -SimulateLostReplyForMove 7'
    $process = [Diagnostics.Process]::Start($info)
    $stderr = $process.StandardError.ReadToEndAsync()
    $null = Expect 'ready' 0
    Send @{op='move';id=7;z=100}
    $fault = Expect 'fault' 7
    if ($null -ne $fault.position -or $fault.detail -notlike 'Simulated loss*' -or
        $fault.detail -like '*Stop unconfirmed*') { throw 'Controller reply loss did not produce the expected fault and stop' }
    if ($fault.motionOutcome -ne 'stopped') { throw 'Fault did not report the verified stop outcome' }
    if (-not $process.WaitForExit(2500) -or $process.ExitCode -ne 1) { throw 'Faulted worker did not exit with an error' }
    Write-Output 'Z worker simulator passed'
} finally {
    try { $process.StandardInput.Close() } catch {}
    [void]$process.WaitForExit(2500)
    $process.Dispose()
}
