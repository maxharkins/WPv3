param(
    [string]$SourceDir = "$PSScriptRoot\openvdb-src",
    [string]$InstallDir = "$PSScriptRoot\install"
)
$ErrorActionPreference = 'Stop'
$commit = 'ecae2bda85744412b0cd47e1b8e1e4e76beb7b88' # OpenVDB v14.0.0
foreach ($tool in @('git','cmake','nvcc','nvidia-smi')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool was not found on PATH. Install the required tool before continuing."
    }
}
nvidia-smi
if ($LASTEXITCODE -ne 0) { throw 'NVIDIA driver check failed.' }
nvcc --version
if (-not (Test-Path (Join-Path $SourceDir '.git'))) {
    git clone https://github.com/AcademySoftwareFoundation/openvdb.git $SourceDir
    if ($LASTEXITCODE -ne 0) { throw 'OpenVDB checkout failed.' }
}
git -C $SourceDir fetch origin tag v14.0.0
if ($LASTEXITCODE -ne 0) { throw 'Fetching the pinned tag failed.' }
$actual = (git -C $SourceDir rev-parse 'v14.0.0^{commit}').Trim()
if ($actual -ne $commit) { throw 'OpenVDB tag does not match the expected commit.' }
git -C $SourceDir checkout --detach $commit
if ($LASTEXITCODE -ne 0) { throw 'Checkout failed.' }
$build = Join-Path $PSScriptRoot 'build-windows'
cmake -S $SourceDir -B $build -A x64 `
    -DOPENVDB_BUILD_CORE=OFF -DOPENVDB_BUILD_BINARIES=OFF `
    -DOPENVDB_BUILD_NANOVDB=ON -DNANOVDB_USE_OPENVDB=OFF `
    -DNANOVDB_USE_TBB=OFF -DNANOVDB_USE_BLOSC=OFF -DNANOVDB_USE_ZLIB=OFF `
    -DNANOVDB_USE_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=75 `
    "-DCMAKE_INSTALL_PREFIX=$InstallDir"
if ($LASTEXITCODE -ne 0) { throw 'NanoVDB configuration failed.' }
cmake --build $build --config Release --target install --parallel
if ($LASTEXITCODE -ne 0) { throw 'NanoVDB build failed.' }
Write-Host "NanoVDB dependency installed to $InstallDir. The WayPoint CUDA backend is not yet implemented."
