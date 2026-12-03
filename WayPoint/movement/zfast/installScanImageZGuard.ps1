param([Parameter(Mandatory=$true)][string]$ScanImageRoot)

$ErrorActionPreference = 'Stop'
$path = Join-Path $ScanImageRoot '+scanimage/+components/Motors.m'
$source = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $path).Path)
$marker = 'waypointz.Scientifica: propagate motor failure'
$section = [regex]::Match($source, '(?ms)^        function moveAxes\(obj,axesXYZ,async\).*?(?=^    %% Alignment methods)')
if (-not $section.Success) { throw 'Expected ScanImage 2023 moveAxes implementation was not found' }
$existing = [regex]::Matches($section.Value,[regex]::Escape($marker)).Count
if ($existing -eq 2) { Write-Output 'WayPoint Z guard is already installed'; return }
if ($existing -ne 0) { throw 'Incomplete WayPoint Z guard found' }
$pattern = '(?m)^(?<indent>\s*?)catch ME(?<nl>\r?\n)(?<log>[ \t]+most\.ErrorHandler\.logAndReportError\(ME,[^\r\n]*?(?<motor>hMotor|activeMotors\{idx\})\.name\)\);)'
if ([regex]::Matches($section.Value,$pattern).Count -ne 2) { throw 'Expected two ScanImage 2023 motor exception handlers' }
$replaced = [regex]::Replace($section.Value,$pattern,{
    param($match)
    $indent = $match.Groups['indent'].Value
    $nl = $match.Groups['nl'].Value
    $motor = $match.Groups['motor'].Value
    $match.Value + $nl + "$indent    if isa($motor,'waypointz.Scientifica') % $marker" + $nl +
        "$indent        rethrow(ME);" + $nl + "$indent    end"
})
$updated = $source.Substring(0,$section.Index) + $replaced + $source.Substring($section.Index+$section.Length)
Copy-Item -LiteralPath $path -Destination "$path.waypoint-original" -ErrorAction Stop
[IO.File]::WriteAllText((Resolve-Path -LiteralPath $path).Path,$updated)
Write-Output 'Installed WayPoint Z guard. Restart MATLAB before loading the instrument.'
