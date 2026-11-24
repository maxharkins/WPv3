param([switch]$Hardware,[switch]$Motion,[int]$Port=49307)
$ErrorActionPreference='Stop'
$exe=Join-Path $PSScriptRoot 'build/proscan-service.exe'
$logDir=Join-Path $PSScriptRoot 'logs'
$null=New-Item -ItemType Directory -Force -Path $logDir
$stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
$argsList=@('--tcp-port',"$Port",'--anchor-x','8597','--anchor-y','-2412','--radius-um','10000')
if(-not $Hardware){$argsList+='--simulate'}
if($Motion){$argsList+='--enable-motion'}
$argsList+=@('--log',('"'+(Join-Path $logDir "$stamp-smoke-service.jsonl")+'"'))
$process=Start-Process -FilePath $exe -ArgumentList $argsList -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput (Join-Path $logDir "$stamp-smoke-stdout.log") `
    -RedirectStandardError (Join-Path $logDir "$stamp-smoke-stderr.log")
$client=$null; $script:stream=$null; $script:buffer=''; $script:state=$null
$script:id=0; $script:events=@(); $script:frames=@(); $script:lastPing=-1000
$clock=[Diagnostics.Stopwatch]::StartNew()
function Send-Stage($op) {
    $script:id++
    $bytes=[Text.Encoding]::ASCII.GetBytes("WP1 $($script:state.session) $($script:id) $op`n")
    $script:stream.Write($bytes,0,$bytes.Length)
    return "$($script:id)"
}
function Pump-Stage {
    if($script:stream.DataAvailable){
        $bytes=[byte[]]::new(16384)
        $count=$script:stream.Read($bytes,0,$bytes.Length)
        if($count -eq 0){throw 'Service disconnected'}
        $script:buffer += [Text.Encoding]::UTF8.GetString($bytes,0,$count)
        while(($end=$script:buffer.IndexOf("`n")) -ge 0){
            $line=$script:buffer.Substring(0,$end);$script:buffer=$script:buffer.Substring($end+1)
            if(-not $line){continue}
            $message=$line | ConvertFrom-Json
            $script:frames += [pscustomobject]@{received_ms=$clock.Elapsed.TotalMilliseconds;message=$message}
            if($message.type -eq 'state'){
                $script:state=$message
                $null=Send-Stage "ACK $($message.sequence)"
            }else{$script:events += $message}
        }
    }
    if($null -ne $script:state -and $clock.Elapsed.TotalMilliseconds-$script:lastPing -gt 500){
        $null=Send-Stage 'PING';$script:lastPing=$clock.Elapsed.TotalMilliseconds
    }
    Start-Sleep -Milliseconds 2
}
function Wait-Stage($predicate,[double]$timeout=5000){
    $start=$clock.Elapsed.TotalMilliseconds
    do {
        Pump-Stage
        if(& $predicate){return}
        if($process.HasExited){throw 'Service process exited'}
    }while($clock.Elapsed.TotalMilliseconds-$start -lt $timeout)
    throw 'Stage smoke-test timeout; no automatic return or replay'
}
function Move-Stage($operation){
    $start=$clock.Elapsed.TotalMilliseconds
    $request=Send-Stage $operation
    Wait-Stage {
        $result=$script:events | Where-Object id -eq $request | Select-Object -Last 1
        if($result -and $result.phase -in @('unknown','failed','stopped','rejected')){throw "Move ${request}: $($result.phase) $($result.detail)"}
        $result -and $result.phase -eq 'completed' -and $script:state.valid -and -not $script:state.moving -and $script:state.active_id -eq '' -and $script:state.service_ms -ge $result.service_ms
    }
    [pscustomobject]@{request=$request;operation=$operation;roundtrip_completion_ms=$clock.Elapsed.TotalMilliseconds-$start;position_um=$script:state.reported_xy_um}
}
try {
    Start-Sleep -Milliseconds 400
    $client=[Net.Sockets.TcpClient]::new();$client.NoDelay=$true;$client.Connect('127.0.0.1',$Port)
    $script:stream=$client.GetStream();$script:stream.WriteTimeout=1000
    Wait-Stage {$script:state -and $script:state.connected -and $script:state.valid -and -not $script:state.moving -and $null -ne $script:state.limit_bits}
    $initial=@($script:state.reported_xy_um)
    $script:state | ConvertTo-Json -Depth 6
    $baselineEnd=$clock.Elapsed.TotalMilliseconds+1000
    while($clock.Elapsed.TotalMilliseconds -lt $baselineEnd){Pump-Stage}
    if($Motion){
        Move-Stage 'MOVE REL 100 0 100' | ConvertTo-Json -Compress
        Move-Stage "MOVE ABS $($initial[0]) $($initial[1]) 100" | ConvertTo-Json -Compress
        $move=Send-Stage 'MOVE REL 1000 0 100'
        Start-Sleep -Milliseconds 50
        $stop=Send-Stage 'STOP'
        Wait-Stage {($script:events | Where-Object { $_.id -eq $stop -and $_.phase -eq 'stopped' }) -and $script:state.valid -and -not $script:state.moving -and $script:state.active_id -eq ''}
        if($script:events | Where-Object { $_.id -eq $move -and $_.phase -eq 'completed' }){throw 'Stopped movement incorrectly completed'}
        Move-Stage "MOVE ABS $($initial[0]) $($initial[1]) 100" | ConvertTo-Json -Compress
        if([Math]::Abs($script:state.reported_xy_um[0]-$initial[0]) -gt 2 -or [Math]::Abs($script:state.reported_xy_um[1]-$initial[1]) -gt 2){throw 'Return position mismatch'}
    }
    $result=[pscustomobject]@{passed=$true;hardware=[bool]$Hardware;motion=[bool]$Motion;initial_um=$initial;final_um=$script:state.reported_xy_um;state=$script:state;events=$script:events;frames=$script:frames}
    $result | ConvertTo-Json -Depth 9 | Set-Content -LiteralPath (Join-Path $logDir "$stamp-smoke-result.json")
    Write-Output "PASS: service TCP/configuration/telemetry; hardware=$Hardware motion=$Motion. Results: $logDir/$stamp-smoke-result.json"
} finally {
    if($Motion -and $script:stream -and $script:state){try{$null=Send-Stage 'STOP';Start-Sleep -Milliseconds 150}catch{}}
    if($client){$client.Dispose()}
    if(-not $process.HasExited){$process.Kill();$process.WaitForExit()}
}
