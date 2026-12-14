param([switch]$Test)
$ErrorActionPreference='Stop'
$compiler=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
if(-not(Test-Path -LiteralPath $compiler)){throw "Windows .NET Framework compiler not found: $compiler"}
$build=Join-Path $PSScriptRoot 'build'
$null=New-Item -ItemType Directory -Force -Path $build
& $compiler /nologo /target:library /optimize+ /reference:System.Web.Extensions.dll "/out:$build/WayPoint.StageTransportV2.dll" (Join-Path $PSScriptRoot 'StageTransport.cs')
if($LASTEXITCODE -ne 0){throw 'Stage transport build failed'}
if($Test) {
    & $compiler /nologo /target:exe /optimize+ "/reference:$build/WayPoint.StageTransportV2.dll" "/out:$build/stage-transport-tests.exe" (Join-Path $PSScriptRoot 'StageTransportTests.cs')
    if($LASTEXITCODE -ne 0){throw 'Stage transport test build failed'}
    & (Join-Path $build 'stage-transport-tests.exe')
    if($LASTEXITCODE -ne 0){throw 'Stage transport tests failed'}
}
