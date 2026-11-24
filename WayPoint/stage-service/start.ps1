param([switch]$Motion,[switch]$Simulate,[int]$Port=49305,[int]$Baud=9600,
    [double]$AnchorX,[double]$AnchorY,[double]$RadiusUm=0)
$ErrorActionPreference='Stop'
$exe=Join-Path $PSScriptRoot 'build/proscan-service.exe'
if(-not(Test-Path -LiteralPath $exe)){throw 'Build first: ./stage-service/build.ps1'}
$logDir=Join-Path $PSScriptRoot 'logs'
$null=New-Item -ItemType Directory -Force -Path $logDir
$arguments=@('--tcp-port',"$Port",'--baud',"$Baud",'--poll-ms','200')
$arguments+=@('--radius-um',$RadiusUm.ToString([Globalization.CultureInfo]::InvariantCulture))
if($PSBoundParameters.ContainsKey('AnchorX') -xor $PSBoundParameters.ContainsKey('AnchorY')){throw 'Supply both -AnchorX and -AnchorY.'}
if($PSBoundParameters.ContainsKey('AnchorX')){
    $arguments+=@('--anchor-x',$AnchorX.ToString([Globalization.CultureInfo]::InvariantCulture),'--anchor-y',$AnchorY.ToString([Globalization.CultureInfo]::InvariantCulture))
}
if($Motion){$arguments+='--enable-motion'}
if($Simulate){$arguments+='--simulate'}
$stamp=(Get-Date -Format 'yyyyMMdd-HHmmss-fff')+"-$Port"
$arguments+=@('--log',('"'+(Join-Path $logDir "$stamp-state.jsonl")+'"'))
$process=Start-Process -FilePath $exe -ArgumentList $arguments -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput (Join-Path $logDir "$stamp-stdout.log") `
    -RedirectStandardError (Join-Path $logDir "$stamp-stderr.log")
Start-Sleep -Milliseconds 300
if($process.HasExited){throw "Service exited. Read stage-service/logs/$stamp-stderr.log"}
[pscustomobject]@{ProcessId=$process.Id;Endpoint="127.0.0.1:$Port";Motion=[bool]$Motion;Simulation=[bool]$Simulate}
