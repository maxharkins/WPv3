param([Parameter(Mandatory=$true)][string]$JobFolder)
# Compatibility for MATLAB code already loaded by the running scan.
# Health inspection is scheduled separately every 20 minutes. This only
# prevents the superseded chat-heartbeat gate from pausing that old code.
$ErrorActionPreference='Stop'
$policyFile=Join-Path $JobFolder 'periodic-health-checks.json'
$heartbeat=Join-Path $JobFolder 'supervisor-heartbeat.txt'
$pidFile=Join-Path $JobFolder 'heartbeat-compatibility.pid'
[IO.File]::WriteAllText($pidFile,[string]$PID)
while(Test-Path -LiteralPath $policyFile){
    $policy=Get-Content -LiteralPath $policyFile -Raw|ConvertFrom-Json
    if($policy.Mode -ne 'periodic-health-checks' -or $policy.JobFolder -ne $JobFolder -or $policy.IntervalMinutes -ne 20){break}
    $states=@(1..2|ForEach-Object{
        $file=Join-Path $JobFolder "object-$_/status.json"
        if(Test-Path -LiteralPath $file){
            try{Get-Content -LiteralPath $file -Raw|ConvertFrom-Json}catch{}
        }
    })
    if($states.Count -eq 2 -and @($states|Where-Object Phase -ne 'Completed').Count -eq 0){break}
    [IO.File]::WriteAllText($heartbeat,[DateTime]::UtcNow.ToString('o'))
    Start-Sleep -Seconds 60
}
