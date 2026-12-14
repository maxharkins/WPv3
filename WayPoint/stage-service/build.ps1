param([string]$Compiler = '',[string]$BuildDirectory = '')
$ErrorActionPreference = 'Stop'
$buildDir = if($BuildDirectory){[IO.Path]::GetFullPath($BuildDirectory)}else{Join-Path $PSScriptRoot 'build'}
$null = New-Item -ItemType Directory -Force -Path $buildDir
if (-not $Compiler) {
    $zig = Get-Command zig -ErrorAction SilentlyContinue
    $cl = Get-Command cl -ErrorAction SilentlyContinue
    $gxx = Get-Command g++ -ErrorAction SilentlyContinue
    $portable = Join-Path $env:TEMP 'waypoint-proscan-toolchain/zig-windows-x86_64-0.13.0/zig.exe'
    if ($zig) { $Compiler = $zig.Source }
    elseif ($cl) { $Compiler = $cl.Source }
    elseif ($gxx) { $Compiler = $gxx.Source }
    elseif (Test-Path -LiteralPath $portable) { $Compiler = $portable }
    else { throw 'No C++ compiler found. Use a VS Developer PowerShell or pass -Compiler path/to/zig.exe (or g++.exe).' }
}
Push-Location $buildDir
$previousZigCache = $env:ZIG_GLOBAL_CACHE_DIR
$env:ZIG_GLOBAL_CACHE_DIR = Join-Path $buildDir 'zig-cache'
try {
    foreach ($target in @('proscan-service', 'proscan-tests')) {
        $source = if ($target -eq 'proscan-service') { 'main.cpp' } else { 'tests.cpp' }
        $source = Join-Path $PSScriptRoot $source
        if ([IO.Path]::GetFileName($Compiler) -eq 'zig.exe') {
            & $Compiler c++ -std=c++17 -O2 -Wall -Wextra $source -o "$target.exe" -lws2_32
        } elseif ([IO.Path]::GetFileName($Compiler) -eq 'cl.exe') {
            & $Compiler /nologo /std:c++17 /EHsc /O2 /W4 $source "/Fe:$target.exe" ws2_32.lib
        } else {
            & $Compiler -std=c++17 -O2 -Wall -Wextra -static $source -o "$target.exe" -lws2_32
        }
        if ($LASTEXITCODE -ne 0) { throw "C++ build failed: $target" }
    }
    & './proscan-tests.exe'
    if ($LASTEXITCODE -ne 0) { throw 'Core tests failed' }
} finally { $env:ZIG_GLOBAL_CACHE_DIR = $previousZigCache; Pop-Location }
