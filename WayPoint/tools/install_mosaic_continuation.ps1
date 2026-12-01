param([Parameter(Mandatory=$true)][string]$StackManagerPath)
# Reversible integration hook; run only against the intended ScanImage copy.
$ErrorActionPreference='Stop'
$target=(Resolve-Path -LiteralPath $StackManagerPath).Path
if([IO.Path]::GetFileName($target) -ne 'StackManager.m'){throw 'Expected StackManager.m'}
$source=[IO.File]::ReadAllText($target).Replace("`r`n","`n")
if($source.Contains('wpMosaicFixedZSupported')){Write-Output "Already installed: $target";return}
if($source.Contains('wpMosaicContinuationSupported')){
    $backup=$target+'.wp-fixed-z-backup'
    if(Test-Path -LiteralPath $backup){throw "Backup already exists: $backup"}
    $source=$source.Replace('        wpMosaicContinuationSupported = true;',"        wpMosaicContinuationSupported = true;`n        wpMosaicFixedZSupported = true;")
    $guard="            % Fixed-plane WP acquisitions must never command any Z actuator.`n            if exist('wpMosaicContinuation','file') && wpMosaicContinuation('preserveZ',obj), return; end`n"
    foreach($signature in @('        function setFocusPosition(obj,val,actuator)','        function goHome(obj)')){
        if(-not $source.Contains($signature)){throw "Missing hook location: $signature"}
        $source=$source.Replace($signature+"`n",$signature+"`n"+$guard)
    }
    Copy-Item -LiteralPath $target -Destination $backup
    [IO.File]::WriteAllText($target,$source.Replace("`n","`r`n"),[Text.UTF8Encoding]::new($false))
    Write-Output "Installed fixed-Z guards: $target; backup: $backup. Restart MATLAB."
    return
}
if(-not $source.Contains('classdef StackManager')){throw 'Unexpected ScanImage source'}
$start=$source.IndexOf("                if ~stackDone`n",$source.IndexOf('function stackDone = endOfAcquisition'))
if($start -lt 0){throw 'Missing slow-Z continuation block'}
$bodyStart=$source.IndexOf("`n",$start)+1
$bodyEnd=$source.IndexOf("                else`n                    % in a looped slow stack",$bodyStart)
if($bodyEnd -lt 0){throw 'Unexpected slow-Z continuation structure'}
$body=$source.Substring($bodyStart,$bodyEnd-$bodyStart)
$replacement=@'
                if ~stackDone
                    % WP releases the next slice from its outer service loop.
                    if ~obj.hSI.active, stackDone = true; return; end
                    if exist('wpMosaicContinuation','file') && ...
                            wpMosaicContinuation('defer',obj,@continueSlowZSlice)
                        return;
                    end
                    continueSlowZSlice();
'@
$source=$source.Substring(0,$start)+$replacement.Replace("`r`n","`n")+"`n"+$source.Substring($bodyEnd)
$anchor="            end`n        `n            function transitionShutter(tf)"
if(($source.Split(@($anchor),[StringSplitOptions]::None)).Count -ne 2){throw 'Unexpected nested function structure'}
$continuation="                function continueSlowZSlice()`n                    if ~obj.hSI.active, return; end`n"+$body+"                end`n"
$source=$source.Replace($anchor,$continuation+$anchor)
$source=$source.Replace('    %% USER PROPS',"    properties (Constant, Hidden)`n        wpMosaicContinuationSupported = true;`n        wpMosaicFixedZSupported = true;`n    end`n`n    %% USER PROPS")
$guard="            % Fixed-plane WP acquisitions must never command any Z actuator.`n            if exist('wpMosaicContinuation','file') && wpMosaicContinuation('preserveZ',obj), return; end`n"
foreach($signature in @('        function setFocusPosition(obj,val,actuator)','        function goHome(obj)')){
    if(-not $source.Contains($signature)){throw "Missing hook location: $signature"}
    $source=$source.Replace($signature+"`n",$signature+"`n"+$guard)
}
$backup=$target+'.wp-mosaic-backup'
if(Test-Path -LiteralPath $backup){throw "Backup already exists: $backup"}
Copy-Item -LiteralPath $target -Destination $backup
[IO.File]::WriteAllText($target,$source.Replace("`n","`r`n"),[Text.UTF8Encoding]::new($false))
Write-Output "Installed: $target"
Write-Output "Backup: $backup"
Write-Output 'Restart MATLAB before using the hook.'
