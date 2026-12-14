param([string]$PythonExe)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
if (-not $PythonExe) {
    $runtime=Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe'
    if (Test-Path -LiteralPath $runtime) { $PythonExe=$runtime }
    else { $PythonExe='python' }
}
$environment=Join-Path $root 'build\python-slicer-env'
& $PythonExe -m venv $environment
if ($LASTEXITCODE -ne 0) { throw 'Python environment creation failed.' }
$workerPython=Join-Path $environment 'Scripts\python.exe'
& $workerPython -m pip install -r (Join-Path $PSScriptRoot 'python-slicer\requirements.txt')
if ($LASTEXITCODE -ne 0) { throw 'Python slicer dependencies failed to install.' }
