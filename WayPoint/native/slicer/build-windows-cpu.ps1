param(
    [string]$VcpkgRoot = "$PSScriptRoot\..\..\build\private\vcpkg",
    [string]$PythonExecutable = ""
)
$ErrorActionPreference = 'Stop'
$VcpkgRoot = (Resolve-Path -LiteralPath $VcpkgRoot).Path
$wayPointRoot = Split-Path (Split-Path $PSScriptRoot)
$overlayRoot = Join-Path $wayPointRoot 'build/private/cpu-ports'
$overlay = Join-Path $overlayRoot 'openvdb'
New-Item -ItemType Directory -Force $overlay | Out-Null
Copy-Item "$VcpkgRoot/ports/openvdb/*" -Destination $overlay -Recurse -Force

# vcpkg's NanoVDB feature enables CUDA by default. Only CPU headers are needed.
$manifestPath = Join-Path $overlay 'vcpkg.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$manifest.features.nanovdb.dependencies = @()
$manifest | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $manifestPath
$portPath = Join-Path $overlay 'portfile.cmake'
$port = Get-Content -LiteralPath $portPath -Raw
$port = $port.Replace('-DNANOVDB_USE_CUDA=ON', '-DNANOVDB_USE_CUDA=OFF')
$port = $port -replace '(?s)    vcpkg_find_cuda\(.*?\n    \)\r?\n', ''
Set-Content -LiteralPath $portPath -Value $port

$env:VCPKG_MAX_CONCURRENCY = '4'
& "$VcpkgRoot/vcpkg.exe" install 'openvdb[nanovdb]:x64-windows' "--overlay-ports=$overlayRoot" --disable-metrics
if ($LASTEXITCODE -ne 0) { throw 'CPU dependency build failed.' }
$cmake = Get-ChildItem "$VcpkgRoot/downloads/tools/cmake*/" -Filter cmake.exe -Recurse |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $cmake) { throw 'vcpkg CMake executable not found.' }
$build = Join-Path $PSScriptRoot 'build'
$options = @('--fresh', '-S', $PSScriptRoot, '-B', $build, '-A', 'x64',
    "-DCMAKE_TOOLCHAIN_FILE=$VcpkgRoot/scripts/buildsystems/vcpkg.cmake")
if ($PythonExecutable) { $options += "-DPython3_EXECUTABLE=$PythonExecutable" }
& $cmake @options
if ($LASTEXITCODE -ne 0) { throw 'Slicer configuration failed.' }
& $cmake --build $build --config Release --parallel 4
if ($LASTEXITCODE -ne 0) { throw 'Slicer build failed.' }
# MATLAB may already have a different TBB on PATH; ship the matching DLLs.
Copy-Item "$VcpkgRoot/installed/x64-windows/bin/*.dll" "$build/Release/" -Force
$ctest = Join-Path (Split-Path $cmake) 'ctest.exe'
& $ctest --test-dir $build -C Release --output-on-failure
if ($LASTEXITCODE -ne 0) { throw 'Slicer tests failed.' }
Write-Host "CPU slicer ready: $build/Release/wpslicer.exe"
