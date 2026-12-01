$ErrorActionPreference = 'Stop'
$wpRoot = Split-Path -Parent $PSScriptRoot
$wpDiagnostics = Join-Path $wpRoot 'build/crash-capture'
New-Item -ItemType Directory -Path $wpDiagnostics -Force | Out-Null
$wpKey = 'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\MATLAB.exe'
& reg.exe query $wpKey 2>$null
if ($LASTEXITCODE -eq 0) {
    $wpBackup = Join-Path $wpDiagnostics ('localdumps-before-' + (Get-Date -Format yyyyMMdd-HHmmss) + '.reg')
    & reg.exe export $wpKey $wpBackup /y
    if ($LASTEXITCODE -ne 0) { throw 'Could not back up existing dump settings.' }
}
& reg.exe add $wpKey /v DumpType /t REG_DWORD /d 2 /f
if ($LASTEXITCODE -ne 0) { throw 'Administrator privileges are required to enable full MATLAB dumps.' }
& reg.exe query $wpKey
if ($LASTEXITCODE -ne 0) { throw 'Full dump setting could not be verified.' }
